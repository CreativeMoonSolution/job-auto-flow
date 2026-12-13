"""Çox-istifadəçili backend üçün verilənlər bazası modelləri."""

import uuid
from datetime import datetime

from sqlalchemy import (
    Boolean,
    Column,
    DateTime,
    ForeignKey,
    Integer,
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
    created_at = Column(DateTime, default=datetime.utcnow)

    user = relationship("User", back_populates="jobs")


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


class BackgroundOperation(Base):
    __tablename__ = "background_operations"

    id = Column(String, primary_key=True, default=_uuid)
    user_id = Column(String, ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    kind = Column(String, nullable=False)
    status = Column(String, nullable=False, default="queued", index=True)
    payload = Column(JSON, nullable=False)
    created_at = Column(DateTime, nullable=False, default=datetime.utcnow)
    updated_at = Column(DateTime, nullable=False, default=datetime.utcnow, onupdate=datetime.utcnow)
