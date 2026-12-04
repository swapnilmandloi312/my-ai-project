// Founder-only access to the existing bounded CEO proposal staging policy.
const activeFounder = c => c?.role === "founder" && c.queueEnabled === true && typeof c.token === "string" && !!c.token;
const actions = {
  enable: {
    enabled: true, label: "Enable bounded staging",
    copy: "Allow the CEO scheduler to stage read-only proposals only. This does not authorize or run any child job. A fresh founder-approved CEO brief and a separately enabled CEO profile are still required.",
    success: "Last confirmed change: bounded staging enabled. Child jobs still need separate authorization.",
  },
  disable: {
    enabled: false, label: "Disable bounded staging",
    copy: "Stop bounded CEO proposal staging. This does not cancel existing requests or change any child-job permissions.",
    success: "Last confirmed change: bounded staging disabled. Existing requests and authorizations were not changed.",
  },
};

export function founderCeoStaging({panel, enable, disable, status, context, confirm, mutate, run}) {
  let pending = false;
  const setVisible = () => {
    panel.hidden = !activeFounder(context());
    enable.disabled = disable.disabled = panel.hidden || pending;
  };
  const reset = () => {
    status.textContent = "";
    setVisible();
  };
  async function change(action) {
    const start = context();
    if (pending || panel.hidden || start?.busy || !activeFounder(start)) return;
    const session = start.token;
    pending = true;
    setVisible();
    try {
      const confirmed = await confirm(action.copy, action.label);
      const latest = context();
      if (confirmed !== true || panel.hidden || latest?.busy ||
          !activeFounder(latest) || session !== latest.token) return;
      await run(async () => {
        const live = context();
        if (panel.hidden || !activeFounder(live) || session !== live.token) return;
        await mutate(session, action.enabled);
        const end = context();
        if (activeFounder(end) && end.token === session) status.textContent = action.success;
      });
    } finally {
      pending = false;
      setVisible();
    }
  }
  enable.onclick = () => change(actions.enable);
  disable.onclick = () => change(actions.disable);
  reset();
  return {sync: setVisible, reset};
}
