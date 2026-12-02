const allowedHosts = new Set(["https://us.i.posthog.com", "https://eu.i.posthog.com"]);
const pageGroups = new Set(["home", "research", "applications", "contact"]);
const ctas = new Set(["work_with_us", "research", "experience_workflow", "subscribe"]);
const conversions = new Set(["contact_submitted", "newsletter_subscribed"]);

// Wire consent and confirmed conversions from the live site's own UI/backend.
// No event contains a raw URL, contact details, form values, or a persistent ID.
export function createSiteAnalytics({
  host, projectToken, traffic, hasConsent, send = globalThis.fetch,
  navigator = globalThis.navigator, newId = () => globalThis.crypto.randomUUID(),
}) {
  if (!allowedHosts.has(host) || !/^phc_[A-Za-z0-9_-]{12,}$/.test(projectToken)
      || !["production", "test"].includes(traffic) || typeof hasConsent !== "function") {
    throw new TypeError("Invalid analytics configuration");
  }
  const pageViews = new Set();
  const completed = new Set();
  let pageId;

  async function capture(event, value) {
    if (!hasConsent() || navigator?.globalPrivacyControl || navigator?.doNotTrack === "1") {
      return false;
    }
    pageId ??= newId();
    try {
      const response = await send(host + "/i/v0/e/", {
        method: "POST",
        credentials: "omit",
        referrerPolicy: "no-referrer",
        redirect: "error",
        keepalive: true,
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          api_key: projectToken,
          event,
          distinct_id: pageId,
          properties: {
            value,
            traffic_class: traffic,
            $geoip_disable: true,
            $process_person_profile: false,
          },
        }),
      });
      return response.ok;
    } catch {
      return false;
    }
  }

  async function once(seen, kind, value) {
    if (seen.has(value)) return false;
    seen.add(value);
    const sent = await capture(kind, value);
    if (!sent) seen.delete(value);
    return sent;
  }

  return {
    pageView: (group) => pageGroups.has(group) ? once(pageViews, "sal_page_view", group) : false,
    ctaClick: (kind) => ctas.has(kind) ? capture("sal_cta_click", kind) : false,
    // Call after the form or booking backend confirms completion.
    confirmedConversion: (kind, confirmed) =>
      confirmed === true && conversions.has(kind) ? once(completed, "sal_conversion", kind) : false,
  };
}
