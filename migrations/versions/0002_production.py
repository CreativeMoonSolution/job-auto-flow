"""Add durable job leases, account lifecycle and the public catalog."""
from alembic import op
import sqlalchemy as sa

revision = "0002_production"
down_revision = "0001_pilot"


def upgrade():
    connection = op.get_bind()
    if "pdf_b64" not in {column["name"] for column in sa.inspect(connection).get_columns("jobs")}:
        op.add_column("jobs", sa.Column("pdf_b64", sa.Text()))
    op.create_table('deleted_accounts',
    sa.Column('subject_hash', sa.String(), nullable=False),
    sa.Column('expires_at', sa.DateTime(), nullable=False),
    sa.PrimaryKeyConstraint('subject_hash')
    )
    with op.batch_alter_table('deleted_accounts', schema=None) as batch_op:
        batch_op.create_index(batch_op.f('ix_deleted_accounts_expires_at'), ['expires_at'], unique=False)

    op.create_table('vacancies',
    sa.Column('id', sa.String(), nullable=False),
    sa.Column('url', sa.Text(), nullable=False),
    sa.Column('source', sa.Text(), nullable=True),
    sa.Column('title', sa.Text(), nullable=True),
    sa.Column('company', sa.Text(), nullable=True),
    sa.Column('raw_text', sa.Text(), nullable=True),
    sa.Column('posted_at', sa.String(), nullable=True),
    sa.Column('salary', sa.String(), nullable=True),
    sa.PrimaryKeyConstraint('id'),
    sa.UniqueConstraint('url')
    )
    with op.batch_alter_table('vacancies', schema=None) as batch_op:
        batch_op.create_index(batch_op.f('ix_vacancies_source'), ['source'], unique=False)

    op.create_table('request_quotas',
    sa.Column('user_id', sa.String(), nullable=False),
    sa.Column('action', sa.String(), nullable=False),
    sa.Column('window_start', sa.DateTime(), nullable=False),
    sa.Column('count', sa.Integer(), nullable=False),
    sa.ForeignKeyConstraint(['user_id'], ['users.id'], ondelete='CASCADE'),
    sa.PrimaryKeyConstraint('user_id', 'action', 'window_start')
    )
    with op.batch_alter_table('request_quotas', schema=None) as batch_op:
        batch_op.create_index(batch_op.f('ix_request_quotas_window_start'), ['window_start'], unique=False)

    with op.batch_alter_table('background_operations', schema=None) as batch_op:
        batch_op.add_column(sa.Column('attempts', sa.Integer(), server_default='0', nullable=False))
        batch_op.add_column(sa.Column('available_at', sa.DateTime(), nullable=True))
        batch_op.add_column(sa.Column('lease_until', sa.DateTime(), nullable=True))
        batch_op.add_column(sa.Column('lease_token', sa.String(), nullable=True))
        batch_op.add_column(sa.Column('idempotency_key', sa.String(), nullable=True))
        batch_op.add_column(sa.Column('request_hash', sa.String(), nullable=True))
        batch_op.create_index('ix_operations_claim', ['kind', 'status', 'available_at', 'created_at'], unique=False)
        batch_op.create_index('ix_operations_client_key', ['user_id', 'kind', 'idempotency_key'], unique=True)

    with op.batch_alter_table('jobs', schema=None) as batch_op:
        batch_op.add_column(sa.Column('document_key', sa.String(), nullable=True))
        batch_op.add_column(sa.Column('vacancy_id', sa.String(), nullable=True))
        batch_op.create_index('ix_jobs_user_score_id', ['user_id', 'match_score', 'id'], unique=False)
        batch_op.create_index(batch_op.f('ix_jobs_vacancy_id'), ['vacancy_id'], unique=False)
        batch_op.create_foreign_key('fk_jobs_vacancy_id', 'vacancies', ['vacancy_id'], ['id'])

    with op.batch_alter_table('source_snapshots', schema=None) as batch_op:
        batch_op.add_column(sa.Column('last_attempt_at', sa.DateTime(), nullable=True))
        batch_op.add_column(sa.Column('refresh_failed', sa.Boolean(), nullable=True))

    with op.batch_alter_table('users', schema=None) as batch_op:
        batch_op.add_column(sa.Column('deletion_requested_at', sa.DateTime(), nullable=True))


    if connection.dialect.name == "postgresql":
        op.execute("""
            INSERT INTO vacancies (id, url, source, title, company, raw_text, posted_at, salary)
            SELECT DISTINCT ON (rtrim(job_url, '/'))
                md5(rtrim(job_url, '/')), rtrim(job_url, '/'), source, title, company,
                raw_text, posted_at, salary
            FROM jobs WHERE NULLIF(rtrim(job_url, '/'), '') IS NOT NULL
            ORDER BY rtrim(job_url, '/'), created_at DESC NULLS LAST, id
            ON CONFLICT (url) DO NOTHING
        """)
        op.execute("""
            UPDATE jobs SET vacancy_id = vacancies.id
            FROM vacancies
            WHERE vacancies.url = rtrim(jobs.job_url, '/') AND jobs.vacancy_id IS NULL
        """)
        op.execute("""
            UPDATE background_operations SET attempts = (payload->>'attempts')::integer
            WHERE payload->>'attempts' ~ '^[0-9]{1,2}$'
        """)


def downgrade():
    raise RuntimeError("Roll back the application with this additive schema, or restore a verified backup.")
