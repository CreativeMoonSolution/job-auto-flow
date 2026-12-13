"""Çox-istifadəçili backend üçün verilənlər bazası modelləri."""

import uuid
from datetime import datetime

from sqlalchemy import (
    Boolean,
    Column,
    DateTime,
    ForeignKey,
    Integer,
    Index,
    JSON,
    String,
    Text,
)
from sqlalchemy.orm import relationship

from database import Base


def _uuid() -> str:
    return str(uuid.uuid4())


class User(Base):
    __tablename__ = "users"

    id = Column(String, primary_key=True, default=_uuid)
    firebase_uid = Column(String, unique=True, nullable=False, index=True)
    email = Column(String)
    name = Column(String)
    plan = Column(String, default="free")  # free | paid
    deletion_requested_at = Column(DateTime)
    created_at = Column(DateTime, default=datetime.utcnow)

    profiles = relationship("Profile", back_populates="user", cascade="all, delete-orphan")
    jobs = relationship("Job", back_populates="user", cascade="all, delete-orphan")
    devices = relationship("DeviceToken", back_populates="user", cascade="all, delete-orphan")


class Profile(Base):
    __tablename__ = "profiles"

    id = Column(String, primary_key=True, default=_uuid)
    user_id = Column(String, ForeignKey("users.id"), nullable=False, index=True)
    full_name = Column(String)
    headline = Column(String)
    email = Column(String)
    phone = Column(String)
    linkedin = Column(String)
    github = Column(String)
    location = Column(String)
    years_experience = Column(Integer)
    core_skills = Column(JSON, default=list)
    experience = Column(JSON, default=list)
    education = Column(JSON, default=list)
    languages = Column(JSON, default=list)
    cv_filename = Column(String)
    created_at = Column(DateTime, default=datetime.utcnow)

    user = relationship("User", back_populates="profiles")


class Job(Base):
    __tablename__ = "jobs"
    __table_args__ = (Index("ix_jobs_user_score_id", "user_id", "match_score", "id"),)

    id = Column(String, primary_key=True, default=_uuid)
    user_id = Column(String, ForeignKey("users.id"), nullable=False, index=True)
    source = Column(String)
    job_url = Column(Text)
    company = Column(String)
    title = Column(String)
    match_score = Column(Integer, default=0)
    selected = Column(Boolean, default=False)
    hr_email = Column(String)
    cv_ready = Column(Boolean, default=False)
    email_subject = Column(Text)
    cover_letter = Column(Text)
    status = Column(String)
    posted_at = Column(String)
    salary = Column(String)
    raw_text = Column(Text)
    pdf_path = Column(Text)
    pdf_url = Column(Text)
    pdf_b64 = Column(Text)
    document_key = Column(String)
    vacancy_id = Column(String, ForeignKey("vacancies.id"), index=True)
    created_at = Column(DateTime, default=datetime.utcnow)

    user = relationship("User", back_populates="jobs")
    vacancy = relationship("Vacancy")


class Application(Base):
    __tablename__ = "applications"

    id = Column(String, primary_key=True, default=_uuid)
    user_id = Column(String, ForeignKey("users.id"), nullable=False, index=True)
    job_id = Column(String, ForeignKey("jobs.id"), index=True)
    company = Column(String)
    title = Column(String)
    channel = Column(String)  # email | manual
    target = Column(Text)
    status = Column(String)
    created_at = Column(DateTime, default=datetime.utcnow)

    user = relationship("User")


class DeviceToken(Base):
    __tablename__ = "device_tokens"

    id = Column(String, primary_key=True, default=_uuid)
    user_id = Column(String, ForeignKey("users.id"), nullable=False, index=True)
    token = Column(Text, nullable=False)
    platform = Column(String, default="android")  # android | ios
    created_at = Column(DateTime, default=datetime.utcnow)

    user = relationship("User", back_populates="devices")


class ScannedUrl(Base):
    """Hər istifadəçinin artıq bildirilmiş elan URL-ləri (dedup üçün)."""

    __tablename__ = "scanned_urls"

    id = Column(String, primary_key=True, default=_uuid)
    user_id = Column(String, ForeignKey("users.id"), nullable=False, index=True)
    url = Column(Text, nullable=False)
    created_at = Column(DateTime, default=datetime.utcnow)

    user = relationship("User")


class SourceSnapshot(Base):
    __tablename__ = "source_snapshots"

    source = Column(Text, primary_key=True)
    vacancies = Column(JSON, nullable=False)
    refreshed_at = Column(DateTime, nullable=False)
    last_attempt_at = Column(DateTime)
    refresh_failed = Column(Boolean)


class Vacancy(Base):
    __tablename__ = "vacancies"

    id = Column(String, primary_key=True, default=_uuid)
    url = Column(Text, unique=True, nullable=False)
    source = Column(Text, index=True)
    title = Column(Text)
    company = Column(Text)
    raw_text = Column(Text)
    posted_at = Column(String)
    salary = Column(String)


class RequestQuota(Base):
    __tablename__ = "request_quotas"

    user_id = Column(String, ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    action = Column(String, primary_key=True)
    window_start = Column(DateTime, primary_key=True, index=True)
    count = Column(Integer, nullable=False)


class DeletedAccount(Base):
    __tablename__ = "deleted_accounts"

    subject_hash = Column(String, primary_key=True)
    expires_at = Column(DateTime, nullable=False, index=True)


class BackgroundOperation(Base):
    __tablename__ = "background_operations"
    __table_args__ = (
        Index("ix_operations_claim", "kind", "status", "available_at", "created_at"),
        Index("ix_operations_client_key", "user_id", "kind", "idempotency_key", unique=True),
    )

    id = Column(String, primary_key=True, default=_uuid)
    user_id = Column(String, ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    kind = Column(String, nullable=False)
    status = Column(String, nullable=False, default="queued", index=True)
    payload = Column(JSON, nullable=False)
    attempts = Column(Integer, default=0, server_default="0", nullable=False)
    available_at = Column(DateTime)
    lease_until = Column(DateTime)
    lease_token = Column(String)
    idempotency_key = Column(String)
    request_hash = Column(String)
    created_at = Column(DateTime, nullable=False, default=datetime.utcnow)
    updated_at = Column(DateTime, nullable=False, default=datetime.utcnow, onupdate=datetime.utcnow)
