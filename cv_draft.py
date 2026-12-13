import re
from urllib.parse import urlsplit, urlunsplit


FIELDS = {
    "full_name": ("ad və soyad", "ad soyad", "full name", "name"),
    "headline": ("peşə", "vəzifə", "peşə və ya vəzifə", "job title", "position", "headline"),
    "location": ("şəhər", "ünvan", "location", "address"),
    "core_skills": ("bacarıqlar", "əsas bacarıqlar", "skills", "key skills", "technical skills"),
    "education": ("təhsil", "education"),
    "languages": ("dillər", "languages"),
}
LIST_FIELDS = {"core_skills", "education", "languages"}
BOUNDARIES = {
    "iş təcrübəsi", "təcrübə", "experience", "work experience", "professional experience",
    "xülasə", "summary", "professional summary", "sertifikatlar", "certifications", "projects",
    "layihələr", "referanslar", "references", "əlaqə", "contact", "email", "e-poçt", "telefon", "phone",
}
FIELD_BY_NAME = {name: field for field, labels in FIELDS.items() for name in labels}
EMAIL = re.compile(r"[\w.+-]+@[\w.-]+\.[a-zA-Z]{2,}")
PHONE = re.compile(r"(?:^|\s)(\+\d[\d .()\-]{6,}\d)(?=$|\s|[;,])")
PROFILE_LINK = re.compile(r"(?:https?://)?(?:www\.)?(?:linkedin\.com/in/|github\.com/)[\w./%-]+", re.I)


def extract(text: str, links: list[str]) -> dict:
    lines = [line.strip() for line in text.splitlines() if line.strip()]
    draft = {}
    section = None
    for line in lines:
        label, colon, value = line.partition(":")
        label = label.strip().replace("İ", "i").lower()
        field = FIELD_BY_NAME.get(label)
        if field or label in BOUNDARIES:
            section = field if field in LIST_FIELDS else None
            if field and colon and value.strip() and section is None:
                draft.setdefault(field, value.strip())
            value = value.strip()
        else:
            value = line
        if section and value:
            entries = re.split(r"[,;•]" if section == "core_skills" else r"[;•]", value)
            draft.setdefault(section, []).extend(item.strip(" -•") for item in entries if item.strip(" -•"))

    header = "\n".join(lines[:10])
    if "full_name" not in draft and lines:
        first = lines[0]
        words = first.split()
        if (
            2 <= len(words) <= 4 and first.casefold() not in {"curriculum vitae", "cover letter"}
            and all(word[0].isupper() and word.replace("-", "").replace("'", "").isalpha() for word in words)
            and (EMAIL.search(header) or PHONE.search(header))
        ):
            draft["full_name"] = first
    if match := EMAIL.search(header):
        draft["email"] = match.group()
    if match := PHONE.search(header):
        phone = match.group(1)
        if 8 <= sum(character.isdigit() for character in phone) <= 15:
            draft["phone"] = phone

    for link in [*links, *PROFILE_LINK.findall(header)]:
        try:
            url = urlsplit(link if "://" in link else "https://" + link)
        except ValueError:
            continue
        host = (url.hostname or "").removeprefix("www.")
        path = url.path.rstrip("/")
        if host == "linkedin.com" and path.startswith("/in/"):
            draft.setdefault("linkedin", urlunsplit(("https", host, path, "", "")))
        if host == "github.com" and path.count("/") == 1 and len(path) > 1:
            draft.setdefault("github", urlunsplit(("https", host, path, "", "")))

    for field in LIST_FIELDS & draft.keys():
        draft[field] = list(dict.fromkeys(draft[field]))[:30]
    return draft
