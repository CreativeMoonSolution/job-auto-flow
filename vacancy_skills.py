import re
from collections.abc import Sequence


SKILLS = {
    "SQL": r"sql|postgresql|mysql|sql server",
    "Python": r"python",
    "Power BI": r"power\s*bi|dax",
    "Excel": r"excel|power query",
    "Tableau": r"tableau",
    "JavaScript": r"javascript|js",
    "TypeScript": r"typescript",
    "React": r"react(?:\.js)?",
    "Java": r"java",
    "C#": r"c\#|\.net|dotnet",
    "Go": r"golang|go language",
    "PHP": r"php|laravel",
    "Flutter": r"flutter|dart",
    "Git": r"git|github|gitlab",
    "Docker": r"docker",
    "Kubernetes": r"kubernetes|k8s",
    "Linux": r"linux|ubuntu",
    "AWS": r"aws|amazon web services",
    "Azure": r"azure",
    "Figma": r"figma",
    "1C": r"1c|1с",
    "IFRS": r"ifrs|mhbs",
    "CRM": r"crm|salesforce",
    "Google Ads": r"google ads|adwords",
    "SEO": r"seo",
    "Meta Ads": r"meta ads|facebook ads",
}

PATTERNS = {
    name: re.compile(rf"(?<!\w)(?:{aliases})(?!\w)", re.IGNORECASE)
    for name, aliases in SKILLS.items()
}


def evidence(title: str, description: str) -> list[dict]:
    result = []
    for skill, pattern in PATTERNS.items():
        in_title = bool(pattern.search(title))
        mentions = in_title + len(pattern.findall(description))
        if mentions:
            result.append({"skill": skill, "mentions": min(mentions, 20), "in_title": in_title})
    return sorted(result, key=lambda item: (item["in_title"], item["mentions"]), reverse=True)


def prioritize(profile_skills: list[str], vacancy_skills: Sequence[str]) -> list[str]:
    positions = {name: index for index, name in enumerate(vacancy_skills)}

    def rank(skill):
        return min(
            (positions[name] for name in vacancy_skills if PATTERNS[name].search(skill)),
            default=len(positions),
        )

    return sorted(profile_skills, key=rank)
