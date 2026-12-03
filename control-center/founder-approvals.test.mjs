import test from "node:test";
import assert from "node:assert/strict";
import {FOUNDER_BATCH_MAX, renderFounderApprovalRows, updateFounderApprovalSelection, founderApprovalConfirmation, enhanceFounderSettings} from "./founder-approvals.mjs";

class Element {
  constructor(ownerDocument, tag) {
    this.ownerDocument = ownerDocument;
    this.tag = tag;
    this.children = [];
    this.dataset = {};
    this.attrs = {};
    this.checked = false;
    this.disabled = false;
    this.textContent = "";
  }
  append(...nodes) { this.children.push(...nodes); }
  replaceChildren(...nodes) { this.children = [...nodes]; }
  after(item) { this.ownerDocument.ids.set(item.id, item); }
  getAttribute(id) { return this.attrs[id]; }
  setAttribute(id, value) { this.attrs[id] = value; }
  querySelectorAll(selector) {
    const all = this.children.flatMap(n => [n, ...n.querySelectorAll("*")]);
    if (selector === "*") return all;
    return all.filter(n => n.tag === "input" && n.type === "checkbox" && (!selector.endsWith(":checked") || n.checked));
  }
}
const fixture = () => {
  const doc = {ids: new Map(), createElement(tag) { return new Element(this, tag); },
    getElementById(id) { return this.ids.get(id); }};
  return {doc, root: doc.createElement("div"), button: doc.createElement("button"), summary: doc.createElement("p")};
};
const rows = Array.from({length: 9}, (_, i) => ({
  id: "AbCdEf01-1234-4567-8888-00000000000" + i,
  category: "model_eval", delivery_tool: "workspace_operations", scope: "Workspace totals",
}));

test("render uses original immutable IDs and plain text scope and never preselects", () => {
  const {root} = fixture();
  const original = Object.freeze({...rows[0], scope: "<example text>"});
  const onChange = () => {};
  renderFounderApprovalRows(root, [original], onChange);
  const [input] = root.querySelectorAll('input[type="checkbox"]');
  assert.equal(input.value, original.id);
  assert.equal(input.checked, false);
  assert.equal(input.onchange, onChange);
  assert.ok(root.querySelectorAll("*").some(e => e.textContent === "Scope: <example text>"));
  assert.equal(founderApprovalConfirmation(root), null);
});

test("eight-selection cap, accessible count and distinct confirmation labels", () => {
  const {root, button, summary} = fixture();
  renderFounderApprovalRows(root, rows);
  assert.equal(updateFounderApprovalSelection(root, button, summary), 0);
  assert.ok(button.disabled);
  const inputs = root.querySelectorAll('input[type="checkbox"]');
  inputs.slice(0, FOUNDER_BATCH_MAX).forEach(input => { input.checked = true; });
  assert.equal(updateFounderApprovalSelection(root, button, summary), 8);
  assert.match(summary.textContent, /^8 selected/);
  assert.equal(button.disabled, false);
  assert.equal(inputs[8].disabled, true);
  assert.match(founderApprovalConfirmation(root), /Request 1 · Model Evaluation/);
  assert.match(founderApprovalConfirmation(root), /Request 8 · Model Evaluation/);
  assert.ok(!founderApprovalConfirmation(root).includes("Request 9"));
  assert.ok(!founderApprovalConfirmation(root).includes(rows[0].id));
  assert.equal(inputs[8].value, rows[8].id);
  inputs[8].checked = true;
  assert.equal(updateFounderApprovalSelection(root, button), 9);
  assert.ok(button.disabled);
  assert.equal(founderApprovalConfirmation(root), null);
  inputs[0].checked = false;
  inputs[8].checked = false;
  updateFounderApprovalSelection(root, button);
  assert.equal(inputs[8].disabled, false);
});

test("settings descriptions are idempotent and leave visibility and handlers unchanged", () => {
  const {doc} = fixture();
  const control = doc.createElement("button");
  control.setAttribute("aria-describedby", "existing");
  const handler = () => {};
  Object.assign(control, {onclick: handler, hidden: true, disabled: true});
  doc.ids.set("stop-jobs", control);
  enhanceFounderSettings(doc);
  enhanceFounderSettings(doc);
  assert.equal(control.getAttribute("aria-describedby"), "existing founder-stop-help");
  assert.equal(control.hidden, true);
  assert.equal(control.disabled, true);
  assert.equal(control.onclick, handler);
  assert.match(doc.getElementById("founder-stop-help").textContent, /existing server control/);
});

test("request states what approval does and keeps SHA and UUID in Advanced details", () => {
  const {root} = fixture();
  const sha = "ab".repeat(20);
  renderFounderApprovalRows(root, [{...rows[0], delivery_tool: "git_revision", scope: sha}]);
  const card = root.children[0];
  const details = card.children.find(child => child.tag === "details");
  const copy = card.children.find(child => child.tag === "label").querySelectorAll("*");
  assert.equal(details.children[0].textContent, "Advanced details");
  assert.ok(details.querySelectorAll("*").some(e => e.textContent === sha));
  assert.ok(details.querySelectorAll("*").some(e => e.textContent === rows[0].id));
  assert.ok(copy.every(e => !e.textContent.includes(sha) && !e.textContent.includes(rows[0].id)));
  assert.ok(copy.some(e => e.textContent.includes("Why approval:")));
  assert.ok(copy.some(e => e.textContent.includes("Read-only · Fixed scope")));
  assert.ok(copy.some(e => e.textContent.includes("Queues one job.")));
  assert.ok(copy.some(e => e.textContent.includes("Cost estimate, retries and authorization duration are not shown here.")));
});
