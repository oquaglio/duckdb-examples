"""Keep the guide in step with the code."""

import re
import sys

import pytest
from conftest import ROOT

DOCS = sorted((ROOT / "docs").glob("*.md"))
MODULE_DOCS = [doc for doc in DOCS if re.match(r"\d\d-", doc.name)]
EXAMPLES = sorted((ROOT / "examples").glob("*/[0-9]*.*"))


def code_blocks(text: str, language: str) -> list[str]:
    return re.findall(rf"^```{language}\n(.*?)^```", text, re.DOTALL | re.MULTILINE)


def solutions(text: str) -> str:
    return "".join(re.findall(r"<details>.*?</details>", text, re.DOTALL))


def runnable_params() -> list:
    """Exercise solutions and cheatsheet snippets, each run on its own."""
    params = []
    for doc in DOCS:
        text = doc.read_text()
        source = text if doc.name == "cheatsheet.md" else solutions(text)
        marks = [pytest.mark.integration] if doc.name[:2] in ("08", "09") else []
        for language in ("sql", "python"):
            for number, code in enumerate(code_blocks(source, language), start=1):
                name = f"{doc.stem}-{language}-{number}"
                params.append(pytest.param(language, code, id=name, marks=marks))
    return params


@pytest.mark.parametrize(("language", "code"), runnable_params())
def test_solutions_and_snippets_run(workspace, language, code):
    if "data/out/12/" in code:
        assert workspace.pipeline().returncode == 0
    if "pg.shop" in code:  # module 08's exercises build on its examples
        for path in EXAMPLES:
            if path.parent.name.startswith("08"):
                assert workspace.example(str(path.relative_to(ROOT))).returncode == 0
    command = ("duckdb", "-bail") if language == "sql" else (sys.executable, "-")
    result = workspace.run(*command, stdin=code)
    assert result.returncode == 0, result.stderr[-2000:]


@pytest.mark.parametrize("doc", MODULE_DOCS, ids=lambda doc: doc.stem)
def test_sql_shown_in_the_guide_is_the_code_that_runs(doc):
    module = next((ROOT / "examples").glob(f"{doc.name[:2]}_*"))
    code = "\n".join(path.read_text() for path in sorted(module.glob("*.sql")))
    body = re.sub(r"<details>.*?</details>", "", doc.read_text(), flags=re.DOTALL)
    for block in code_blocks(body, "sql"):
        assert block.strip() in code, f"{doc.name} shows SQL that isn't in {module.name}:\n{block}"


def test_every_example_is_documented_and_every_path_exists():
    text = "\n".join(doc.read_text() for doc in DOCS)
    mentioned = set(re.findall(r"just example (examples/\S+\.(?:sql|py))", text))
    assert all((ROOT / path).is_file() for path in mentioned)
    assert {str(path.relative_to(ROOT)) for path in EXAMPLES} <= mentioned


@pytest.mark.parametrize("doc", DOCS, ids=lambda doc: doc.stem)
def test_links_between_docs_work(doc):
    for target in re.findall(r"\]\(([^)#:]+?)(?:#[^)]*)?\)", doc.read_text()):
        assert (doc.parent / target).exists(), f"{doc.name} links to missing {target}"
