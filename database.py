"""Verilənlər bazası təməli: SQLAlchemy engine + session + Base.

Render-də Postgres üçün DATABASE_URL, lokal tərtibat üçün isə SQLite
fallback istifadə olunur. Çox-istifadəçili mobile backend bunun əsasında qurulur.
"""

import os

from dotenv import load_dotenv
from sqlalchemy import create_engine, text
from sqlalchemy.orm import declarative_base, sessionmaker

load_dotenv()

DATABASE_URL = (os.getenv("DATABASE_URL") or os.getenv("INTERNAL_DATABASE_URL") or "").strip()

# Render `postgres://` verir; SQLAlchemy 2.1 default olaraq `psycopg` (v3) gözləyir,
# bizdə isə `psycopg2-binary` var — ona görə explicit `+psycopg2` driver-ı seçirik.
if DATABASE_URL.startswith("postgres://"):
    DATABASE_URL = DATABASE_URL.replace("postgres://", "postgresql+psycopg2://", 1)
elif DATABASE_URL.startswith("postgresql://"):
    DATABASE_URL = DATABASE_URL.replace("postgresql://", "postgresql+psycopg2://", 1)

# Lokal tərtibat üçün SQLite fallback — PostgreSQL təyin olunmayanda rahat işləyir.
_is_sqlite = False
if not DATABASE_URL:
    DATABASE_URL = "sqlite:///./job_autoflow.db"
    _is_sqlite = True

_connect_args = {"check_same_thread": False} if DATABASE_URL.startswith("sqlite") else {}

engine = create_engine(DATABASE_URL, connect_args=_connect_args, pool_pre_ping=True)
SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)
Base = declarative_base()


def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()


def init_db():
    Base.metadata.create_all(bind=engine)
    _apply_light_migrations()


def _apply_light_migrations():
    """Alembic olmadan yüngül miqrasiya — mövcud cədvələ yeni sütunlar əlavə edir.

    `create_all` yalnız YENİ cədvəlləri yaradır, mövcud cədvələ sütun əlavə etmir.
    Deploy-dan sonra yeni sütunlar burada təmin olunur.
    """
    if engine.dialect.name != "postgresql":
        return  # SQLite yeni DB-də artıq tam yaradılır
    additions = {
        "jobs": ["pdf_b64 TEXT"],
    }
    with engine.begin() as conn:
        for table, cols in additions.items():
            for col in cols:
                try:
                    conn.execute(text(f"ALTER TABLE {table} ADD COLUMN IF NOT EXISTS {col}"))
                except Exception as exc:
                    print(f"Miqrasiya xətası ({table}.{col}): {exc}")