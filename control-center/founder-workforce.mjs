// Read-only workforce explorer. Static roster is not a production count.
const departments = [
  ["executive", "Executive Management", [["ceo", "CEO"]]],
  ["research", "Research and Intelligence", [
    ["research", "Research"], ["model_eval", "Model Evaluation"], ["market_research", "Market Research"],
    ["competitive_intelligence", "Competitive Intelligence"], ["knowledge_ops", "Knowledge Operations"],
  ]],
  ["engineering", "Engineering and Product", [
    ["engineering", "Engineering"], ["architecture", "Architecture"], ["backend", "Backend"],
    ["frontend", "Frontend"], ["devops", "DevOps"], ["data_engineering", "Data Engineering"],
    ["automation", "Automation"], ["integration", "Integration"], ["product", "Product"],
    ["quality", "Quality"], ["technical_writing", "Technical Writing"], ["developer_relations", "Developer Relations"],
  ]],
  ["security", "Security and Reliability", [
    ["security", "Security"], ["privacy", "Privacy"], ["compliance", "Compliance"],
    ["observability", "Observability"], ["incident_response", "Incident Response"], ["it_ops", "IT Operations"],
  ]],
  ["growth", "Growth and Commercial", [
    ["growth", "Growth"], ["partnership", "Partnership"], ["content_strategy", "Content Strategy"],
    ["video_production", "Video Production"], ["seo", "SEO"], ["marketing_analytics", "Marketing Analytics"],
    ["lead_research", "Lead Research"], ["sales_ops", "Sales Operations"], ["customer_success", "Customer Success"],
  ]],
  ["operations", "Business Operations", [
    ["finance", "Finance"], ["finance_ops", "Finance Operations"], ["hr_ops", "HR Operations"],
    ["support_ops", "Support Operations"], ["procurement", "Procurement"], ["legal_ops", "Legal Operations"],
    ["recruiting", "Recruiting"],
  ]],
];

export const workforceDepartments = Object.freeze(departments.map(([id, name]) => Object.freeze({id, name})));
const roster = departments.flatMap(([departmentId, department, entries]) =>
  entries.map(([category, name]) => Object.freeze({category, name, departmentId, department})));
const categories = new Set(roster.map(row => row.category));
const statusLabels = Object.freeze({
  verified: "Recurring verified", waiting: "First run verified", historical: "Earlier output only",
  empty: "No evidence recorded", unknown: "Evidence unavailable",
});
const queueLabels = Object.freeze({
  pending: "Awaiting approval", queued: "Queued", running: "Running", succeeded: "Succeeded",
  failed: "Failed", cancelled: "Cancelled", blocked: "Blocked",
});
const count = value => Number.isSafeInteger(value) && value >= 0 ? value : null;
const bool = value => typeof value === "boolean" ? value : null;
const parseTimestamp = value => typeof value === "string" &&
  /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})$/i.test(value) &&
  Number.isFinite(Date.parse(value)) ? Date.parse(value) : null;
const utc = new Intl.DateTimeFormat("en-GB", {
  timeZone: "UTC", day: "numeric", month: "short", year: "numeric", hour: "2-digit", minute: "2-digit",
});

function categoryMap(rows, reduce = first => first) {
  const result = new Map();
  if (!Array.isArray(rows)) return result;
  for (const row of rows) {
    const category = row?.category;
    if (!categories.has(category)) continue;
    result.set(category, result.has(category) ? reduce(result.get(category), row) : row);
  }
  return result;
}

function newer(a, b) {
  const timestamp = row => parseTimestamp(row?.updated_at) ?? parseTimestamp(row?.created_at) ?? -Infinity;
  return timestamp(b) > timestamp(a) ? b : a;
}

export function buildWorkforce({profiles, acceptance, jobs, deliverables} = {}) {
  const rowProfiles = categoryMap(profiles);
  const ledger = categoryMap(acceptance);
  const recentJobs = categoryMap(jobs, newer);
  const recentDeliverables = categoryMap(deliverables);
  return roster.map(agent => {
    const row = ledger.get(agent.category);
    const job = recentJobs.get(agent.category);
    const verifiedRuns = count(row?.scheduled_receipts);
    const verifiedAt = parseTimestamp(row?.last_verified_at);
    const historical = parseTimestamp(row?.last_deliverable_at) !== null || recentDeliverables.has(agent.category);
    const confirmedNoHistorical = !!row && Object.hasOwn(row, "last_deliverable_at") && row.last_deliverable_at === null;
    const evidenceStatus = verifiedRuns >= 2 ? "verified"
      : verifiedRuns === 1 ? "waiting"
      : historical ? "historical"
      : verifiedRuns === 0 && confirmedNoHistorical ? "empty" : "unknown";
    return {
      ...agent, evidenceStatus, evidenceLabel: statusLabels[evidenceStatus], verifiedRuns, verifiedAt,
      paused: bool(rowProfiles.get(agent.category)?.paused) ?? bool(row?.paused),
      blockedTasks: count(row?.blocked_tasks),
      queueState: typeof job?.state === "string" && Object.hasOwn(queueLabels, job.state) ? queueLabels[job.state] : null,
    };
  });
}

export function filterWorkforce(rows, {search = "", department = "all", status = "all"} = {}) {
  const query = typeof search === "string" ? search.trim().toLowerCase().split(/\s+/).filter(Boolean) : [];
  return rows.filter(row => {
    if (department !== "all" && row.departmentId !== department) return false;
    if (status === "blocked" ? !(row.blockedTasks > 0)
      : status === "paused" ? row.paused !== true
      : status !== "all" && row.evidenceStatus !== status) return false;
    const haystack = [row.name, row.category.replaceAll("_", " "), row.department, row.evidenceLabel].join(" ").toLowerCase();
    return query.every(word => haystack.includes(word));
  });
}

export function renderFounderWorkforce(root, options = {}) {
  if (!root?.ownerDocument) throw new TypeError("A workforce mount element is required");
  const doc = root.ownerDocument;
  const agentRows = buildWorkforce(options);
  function el(tag, className, value) {
    const node = doc.createElement(tag);
    if (className) node.className = className;
    if (value !== undefined) node.textContent = value;
    return node;
  }
  function select(label, choices) {
    const field = el("label", "fw-field");
    const input = el("select", "fw-select");
    field.append(el("span", "fw-label", label), input);
    for (const [value, name] of choices) {
      const opt = el("option", "", name);
      opt.value = value;
      input.append(opt);
    }
    return [field, input];
  }
  const section = el("div", "fw-explorer");
  const intro = el("p", "fw-intro", "Browse agents by team. Recurring verified means at least two independently verified scheduled runs; it does not mean the agent runs every hour.");
  const controls = el("div", "fw-controls");
  const searchField = el("label", "fw-field");
  const search = el("input", "fw-search");
  search.type = "search";
  search.placeholder = "Search by agent or team";
  search.maxLength = 100;
  searchField.append(el("span", "fw-label", "Search agents"), search);
  const [departmentField, department] = select("Team", [["all", "All teams"], ...workforceDepartments.map(d => [d.id, d.name])]);
  const [statusField, status] = select("Status", [["all", "All statuses"], ...Object.entries(statusLabels),
    ["blocked", "Has blocked tasks"], ["paused", "Paused controls"]]);
  const tally = el("p", "fw-tally");
  tally.setAttribute("role", "status");
  tally.setAttribute("aria-live", "polite");
  const groups = el("div", "fw-groups");
  controls.append(searchField, departmentField, statusField);
  section.append(intro, controls, tally, groups);
  root.replaceChildren(section);

  function card(row) {
    const item = el("article", "fw-card");
    const header = el("div", "fw-card-header");
    header.append(el("h4", "fw-card-name", row.name), el("span", "fw-badge fw-badge--" + row.evidenceStatus, row.evidenceLabel));
    const facts = el("dl", "fw-card-facts");
    const entries = [
      ["Scheduled runs verified", row.verifiedRuns ?? "Unavailable"],
      ["Control", row.paused === true ? "Paused" : row.paused === false ? "Not paused" : "Unavailable"],
      ["Blocked tasks", row.blockedTasks ?? "Unavailable"],
    ];
    if (row.queueState) entries.push(["Recent queue state", row.queueState]);
    if (row.verifiedAt !== null) entries.push(["Last verified", utc.format(row.verifiedAt) + " UTC"]);
    for (const [term, value] of entries) {
      const line = el("div", "fw-fact");
      line.append(el("dt", "", term), el("dd", "", String(value)));
      facts.append(line);
    }
    item.append(header, facts);
    return item;
  }

  function repaint() {
    const shown = filterWorkforce(agentRows, {search: search.value, department: department.value || "all", status: status.value || "all"});
    tally.textContent = shown.length + " of " + agentRows.length + " agents shown";
    groups.replaceChildren();
    if (!shown.length) {
      groups.append(el("p", "fw-empty", "No agents match these filters. Try another team, status, or search."));
      return;
    }
    for (const team of workforceDepartments) {
      const rows = shown.filter(row => row.departmentId === team.id);
      if (!rows.length) continue;
      const group = el("section", "fw-team");
      const heading = el("h3", "fw-team-title", team.name);
      const grid = el("div", "fw-grid");
      grid.append(...rows.map(card));
      group.append(heading, grid);
      groups.append(group);
    }
  }

  search.addEventListener("input", repaint);
  department.addEventListener("change", repaint);
  status.addEventListener("change", repaint);
  repaint();
  return agentRows;
}
export const renderWorkforce = renderFounderWorkforce;
