"""Validate the strategic portfolio and project dependency-ready task drafts."""
import argparse
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REGISTER = Path(__file__).with_name("initiatives.json")
INITIATIVES = {
    "ai-work-observatory", "agent-harness-service", "solution-engineering",
    "finance-operations", "adaptive-intelligence",
}
ID = re.compile(r"[a-z][a-z0-9-]{1,63}")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def object_with(value, keys, location):
    require(isinstance(value, dict) and value.keys() == set(keys.split()), f"invalid {location} fields")


def string(value, field):
    require(isinstance(value, str) and value.strip(), f"invalid {field}")


def unique_list(value, location):
    require(isinstance(value, list) and all(isinstance(x, str) and x for x in value)
            and len(value) == len(set(value)), f"invalid {location}")


def validate(register, valid_roles, source_root=ROOT):
    object_with(register, "schema_version initiatives", "register")
    require(type(register["schema_version"]) is int and register["schema_version"] == 1, "unsupported version")
    require(isinstance(register["initiatives"], list), "invalid initiatives")
    initiatives, tasks = set(), {}
    source_root = source_root.resolve()
    for initiative in register["initiatives"]:
        object_with(initiative, "id name owner objective tasks", "initiative")
        key = initiative["id"]
        require(isinstance(key, str) and key in INITIATIVES and key not in initiatives, "invalid initiative ID")
        initiatives.add(key)
        for field in ("name", "objective", "owner"):
            string(initiative[field], field)
        require(initiative["owner"] in valid_roles, f"unknown initiative owner: {initiative['owner']}")
        require(isinstance(initiative["tasks"], list) and initiative["tasks"], f"{key}: no tasks")
        for task in initiative["tasks"]:
            object_with(task, "id owner title scope priority depends_on evidence_refs acceptance", "task")
            task_id = task["id"]
            require(isinstance(task_id, str) and ID.fullmatch(task_id) and task_id.startswith("portfolio-")
                    and task_id not in tasks, "invalid or duplicate task ID")
            for field in ("title", "scope", "owner"):
                string(task[field], field)
            require(task["owner"] in valid_roles, f"{task_id}: invalid owner")
            require(task["priority"] in ("P0", "P1", "P2"), f"{task_id}: invalid priority")
            unique_list(task["depends_on"], "dependencies")
            unique_list(task["evidence_refs"], "evidence references")
            require(task["evidence_refs"], f"{task_id}: missing repository evidence")
            for ref in task["evidence_refs"]:
                relative = Path(ref)
                path = (source_root / relative).resolve()
                require(not relative.is_absolute() and ".." not in relative.parts
                        and path.is_relative_to(source_root) and path.is_file(), f"{task_id}: invalid evidence path {ref}")
            acceptance = task["acceptance"]
            object_with(acceptance, "metric operator target protocol requires_independent_review", "acceptance")
            string(acceptance["metric"], "metric")
            string(acceptance["protocol"], "protocol")
            require(type(acceptance["target"]) is int and acceptance["target"] >= 0
                    and acceptance["operator"] in ("eq", "gte"), f"{task_id}: invalid KPI target")
            require(acceptance["requires_independent_review"] is True, f"{task_id}: independent review required")
            tasks[task_id] = task
    require(initiatives == INITIATIVES, "missing initiatives")
    visiting, visited = set(), set()

    def visit(task_id):
        require(task_id in tasks, f"missing dependency {task_id}")
        require(task_id not in visiting, f"dependency cycle at {task_id}")
        if task_id not in visited:
            visiting.add(task_id)
            for dependency in tasks[task_id]["depends_on"]:
                visit(dependency)
            visiting.remove(task_id)
            visited.add(task_id)

    for task_id in tasks:
        visit(task_id)
    return tasks


def ready_drafts(tasks, reviewed_ids=()):
    """Project tasks using provided review IDs; this does not verify those reviews."""
    reviewed_ids = set(reviewed_ids)
    require(reviewed_ids <= tasks.keys(), "unknown reviewed task")
    for task_id in reviewed_ids:
        require(set(tasks[task_id]["depends_on"]) <= reviewed_ids, f"reviewed task missing prerequisite: {task_id}")
    return [
        {"task_id": key, "category": task["owner"], "title": task["title"],
         "priority": task["priority"], "status": "pending", "evidence_refs": task["evidence_refs"]}
        for key, task in sorted(tasks.items(), key=lambda entry: (entry[1]["priority"], entry[0]))
        if key not in reviewed_ids and set(task["depends_on"]) <= reviewed_ids
    ]


def main():
    from swapnil_ai_labs.forty_profiles import PROFILES
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--reviewed", action="append", default=[], metavar="TASK_ID",
                        help="include a task ID from the separately reviewed task ledger")
    args = parser.parse_args()
    try:
        tasks = validate(json.loads(REGISTER.read_text(encoding="utf-8")), PROFILES)
        drafts = ready_drafts(tasks, args.reviewed)
    except (ValueError, OSError) as error:
        parser.error(str(error))
    print(json.dumps({"schema_version": 1, "mode": "draft_only", "ready": drafts}, indent=2))


if __name__ == "__main__":
    main()
