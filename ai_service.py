import json
import os
from secrets import compare_digest
from threading import BoundedSemaphore
from urllib.parse import urlsplit

from fastapi import FastAPI, Header, HTTPException
from openai import OpenAI, OpenAIError
from pydantic import BaseModel, Field, field_validator

from vacancy_skills import SKILLS


app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)
token = os.environ["AI_SERVICE_TOKEN"]
if not token:
    raise RuntimeError("AI_SERVICE_TOKEN is required.")

model = os.getenv("AI_MODEL_NAME", "")
base_url = os.getenv("AI_MODEL_BASE_URL", "")
public_vacancies_only = (
    os.getenv("AI_MODEL_SCOPE") == "public_vacancies"
    or urlsplit(base_url).hostname == "generativelanguage.googleapis.com"
)
client = (
    OpenAI(
        base_url=base_url,
        api_key=os.getenv("AI_MODEL_API_KEY") or "local",
        timeout=120,
        max_retries=0,
    )
    if base_url and model else None
)
slot = BoundedSemaphore(1)


class Generation(BaseModel):
    system: str = Field(min_length=1, max_length=30_000)
    input: str = Field(min_length=1, max_length=180_000)


class SkillEvidence(BaseModel):
    skill: str
    mentions: int = Field(ge=1, le=20)
    in_title: bool

    @field_validator("skill")
    @classmethod
    def supported_skill(cls, value):
        if value not in SKILLS:
            raise ValueError("Unknown skill.")
        return value


class VacancyEvidence(BaseModel):
    skills: list[SkillEvidence] = Field(min_length=1, max_length=len(SKILLS))


@app.get("/healthz")
def health():
    return {
        "ok": True,
        "model_configured": client is not None,
        "model_scope": "public_vacancies" if public_vacancies_only else "private",
    }


def _authenticate(authorization: str):
    if not compare_digest(authorization.encode(), f"Bearer {token}".encode()):
        raise HTTPException(401, "Invalid service token.")
    if client is None:
        raise HTTPException(503, "Model is not configured.")


def _complete(system: str, content: str, max_tokens: int, *, timeout: int = 120):
    if not slot.acquire(blocking=False):
        raise HTTPException(503, "Model is busy.")
    try:
        result = client.chat.completions.create(
            model=model,
            messages=[
                {"role": "system", "content": system},
                {"role": "user", "content": content},
            ],
            temperature=0.2,
            max_tokens=max_tokens,
            timeout=timeout,
        )
    except OpenAIError:
        raise HTTPException(502, "Model request failed.") from None
    finally:
        slot.release()
    if not result.choices or not result.choices[0].message.content:
        raise HTTPException(502, "Model returned an empty result.")
    return result.choices[0].message.content


@app.post("/internal/generate")
def generate(payload: Generation, authorization: str = Header(default="")):
    _authenticate(authorization)
    if public_vacancies_only:
        raise HTTPException(403, "This model only accepts public vacancy skill evidence.")
    return {"text": _complete(payload.system, payload.input, 2048)}


@app.post("/internal/vacancy-skills")
def vacancy_skills(payload: VacancyEvidence, authorization: str = Header(default="")):
    _authenticate(authorization)
    allowed = [item.skill for item in payload.skills]
    raw = _complete(
        'Rank the provided skills for a public vacancy. Prioritize skills in the title, then '
        'skills mentioned often. Return only a JSON object with an ordered "skills" array. '
        'Use only the names in the input and do not change their spelling.',
        json.dumps([item.model_dump() for item in payload.skills]),
        512,
        timeout=20,
    ).strip()
    if raw.startswith("```") and raw.endswith("```"):
        raw = raw.partition("\n")[2][:-3].strip()
    try:
        ordered = json.loads(raw)["skills"]
    except (ValueError, KeyError, TypeError):
        raise HTTPException(502, "Invalid skill ranking from model.") from None
    if not isinstance(ordered, list) or not ordered or any(skill not in allowed for skill in ordered):
        raise HTTPException(502, "Invalid skill ranking from model.")
    return {"skills": list(dict.fromkeys([*ordered, *allowed]))}
