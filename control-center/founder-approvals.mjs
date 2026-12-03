// Presentation only. The existing authenticated POST and confirmation gates own all effects.
export const FOUNDER_BATCH_MAX = 8;
const TOOL_LABELS = Object.freeze({
  git_revision: "Read a public GitHub commit",
  developer_docs_manifest: "Read public developer documentation at the specified commit",
  crossref_doi: "Read public Crossref citation information",
  world_bank_indicator: "Read public World Bank indicators",
  world_bank_quality: "Review public World Bank data quality",
  world_bank_forecast: "Evaluate a forecast using public World Bank data",
  npm_download_comparison: "Compare public npm download figures",
  workspace_operations: "Read authorized workspace activity",
});

function node(doc, name, value, className) {
  const element = doc.createElement(name);
  if (value !== undefined) element.textContent = value;
  if (className) element.className = className;
  return element;
}

function displayCategory(value) {
  return value.replace(/[_-]+/g, " ").replace(/^[a-z]/, c => c.toUpperCase());
}

export function renderFounderApprovalRows(root, rows, onChange) {
  const doc = root.ownerDocument;
  const cards = rows.map(row => {
    const category = displayCategory(row.category);
    const action = Object.hasOwn(TOOL_LABELS, row.delivery_tool)
      ? TOOL_LABELS[row.delivery_tool]
      : "Read-only review (" + row.delivery_tool + ")";
    const card = node(doc, "article", undefined, "founder-approval-card");
    const label = node(doc, "label", undefined, "founder-approval-option");
    const checkbox = node(doc, "input");
    checkbox.type = "checkbox";
    // Do not normalize, truncate or reconstruct the authenticated job UUID.
    checkbox.value = row.id;
    checkbox.dataset.founderApprovalCategory = category;
    checkbox.onchange = onChange;
    const copy = node(doc, "span", undefined, "founder-approval-content");
    copy.append(node(doc, "strong", category), node(doc, "span", action),
      node(doc, "small", "Scope: " + row.scope));
    label.append(checkbox, copy);
    const details = node(doc, "details", undefined, "founder-approval-id");
    details.append(node(doc, "summary", "Job ID"), node(doc, "code", row.id));
    card.append(label, details);
    return card;
  });
  root.replaceChildren(...cards);
}

export function updateFounderApprovalSelection(root, button, summary = null) {
  const inputs = [...root.querySelectorAll('input[type="checkbox"]')];
  const count = inputs.filter(input => input.checked).length;
  button.disabled = count === 0 || count > FOUNDER_BATCH_MAX;
  button.textContent = count === 0 ? "Approve selected jobs"
    : "Approve " + count + " selected " + (count === 1 ? "job" : "jobs");
  for (const input of inputs) input.disabled = count >= FOUNDER_BATCH_MAX && !input.checked;
  if (summary) summary.textContent = count + " selected · Up to " + FOUNDER_BATCH_MAX + " per approval";
  return count;
}

export function founderApprovalConfirmation(root) {
  const selected = [...root.querySelectorAll('input[type="checkbox"]:checked')];
  if (selected.length === 0 || selected.length > FOUNDER_BATCH_MAX) return null;
  const items = selected.map(input => "• " + input.dataset.founderApprovalCategory + " · " + input.value);
  return "Approve exactly these read-only jobs?\n\n" + items.join("\n")
    + "\n\nApproval puts these jobs in the queue. The emergency stop, agent pauses and attempt limits still apply.";
}

function describe(doc, controlId, id, message) {
  const control = doc.getElementById(controlId);
  if (!control) return;
  let help = doc.getElementById(id);
  if (!help) {
    help = node(doc, "p", undefined, "founder-setting-help");
    help.id = id;
    control.after(help);
  }
  help.textContent = message;
  const descriptions = new Set((control.getAttribute("aria-describedby") || "").split(/\s+/).filter(Boolean));
  descriptions.add(id);
  control.setAttribute("aria-describedby", [...descriptions].join(" "));
}

export function enhanceFounderSettings(doc = document) {
  describe(doc, "attempt-limit", "founder-attempt-help",
    "Total job attempts allowed for this workspace, not a money limit or the hourly scheduler limit.");
  describe(doc, "resume-jobs", "founder-resume-help",
    "Review the number before enabling approved workspace jobs. This does not approve pending jobs.");
  describe(doc, "stop-jobs", "founder-stop-help",
    "Stops workspace execution and requests cancellation through the existing server control.");
  describe(doc, "schedule-occurrences", "founder-repeat-help",
    "The most future approvals this schedule may grant. Past activity is not included.");
  describe(doc, "revoke-recurring", "founder-revoke-help",
    "Revokes future schedule approvals only. Already queued jobs are handled separately.");
}
