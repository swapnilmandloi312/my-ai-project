import { strict as assert } from "node:assert";
import { test } from "node:test";
import { createSiteAnalytics } from "./posthog.mjs";

test("sends only consented allowlisted events and separates test traffic", async () => {
  const requests = [];
  let consent = false;
  const analytics = createSiteAnalytics({
    host: "https://us.i.posthog.com",
    projectToken: "phc_example_token_0123",
    traffic: "test",
    hasConsent: () => consent,
    navigator: {},
    newId: () => "ephemeral-page-id",
    send: async (url, options) => {
      requests.push({ url, options, payload: JSON.parse(options.body) });
      return { ok: true };
    },
  });

  assert.equal(await analytics.pageView("home"), false);
  consent = true;
  assert.equal(await analytics.pageView("/?email=private@example.test"), false);
  assert.equal(await analytics.pageView("home"), true);
  assert.equal(await analytics.pageView("home"), false);
  assert.equal(await analytics.ctaClick("work_with_us"), true);
  assert.equal(await analytics.confirmedConversion("contact_submitted", false), false);
  assert.equal(await analytics.confirmedConversion("contact_submitted", true), true);
  assert.equal(await analytics.confirmedConversion("contact_submitted", true), false);
  assert.deepEqual(requests.map(({ payload }) => payload.event),
    ["sal_page_view", "sal_cta_click", "sal_conversion"]);
  for (const { payload, options } of requests) {
    assert.equal(payload.properties.traffic_class, "test");
    assert.equal(payload.properties.$geoip_disable, true);
    assert.equal(payload.properties.$process_person_profile, false);
    assert.equal(options.credentials, "omit");
    assert.equal(options.referrerPolicy, "no-referrer");
  }
});

test("honors global privacy control and rejects unapproved destinations", async () => {
  const config = {
    host: "https://eu.i.posthog.com",
    projectToken: "phc_example_token_0123",
    traffic: "production",
    hasConsent: () => true,
    navigator: { globalPrivacyControl: true },
    send: () => assert.fail("privacy preference bypassed"),
  };
  assert.equal(await createSiteAnalytics(config).pageView("home"), false);
  assert.throws(() => createSiteAnalytics({ ...config, host: "https://example.test" }), TypeError);
});
