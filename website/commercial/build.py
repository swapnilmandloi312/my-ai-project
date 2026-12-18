"""Opt-in static preview. Run from repo root. Does not replace the research build."""
from pathlib import Path
from shutil import copyfile

here = Path(__file__).parent
out = Path('preview-v3')
base = 'https://swapnilailabs.in'
portfolio = 'https://n8n.io/creators/swapnil-mandloi/'
nav = {'solutions':'Solutions','partners':'Partners','case-studies':'Proof','resources':'Resources','book':'Request a call'}
cta = '<a class="btn" href="/assessment/">Assess your workflow ↗</a>'
book = '<a class="btn" href="/book/">Request a discovery call ↗</a>'
def cards(*pairs):
    return '<div class="cards">'+''.join(f'<article><small>0{i} /</small><h2>{title}</h2><p>{body}</p></article>' for i,(title,body) in enumerate(pairs,1))+'</div>'

demo = """<section class="console"><small>INTAKE TEST &nbsp; / &nbsp; SYNTHETIC DATA</small>
<h2>Try the handoff</h2><p>Send a sample request twice. See what happens to the second one.</p>
<div class="ticket">ACME STUDIO <span>REQ–104</span></div>
<div id="trace" role="status">Ready for a sample request</div>
<button id="run">Run sample →</button> <button id="reset">Reset</button></section>"""
scoring = """<section id="score"><h2>Opportunity scorecard</h2><fieldset><legend>Where does the process hurt?</legend>""" + ''.join(f'<label><input type="checkbox">{x}</label>' for x in ['Requests arrive every week','Someone copies data by hand','Requests have missed an agreed deadline','The team tracks the cost of delays']) + """</fieldset><fieldset><legend>Agency delivery readiness</legend>""" + ''.join(f'<label><input type="checkbox">{x}</label>' for x in ['One owner can sign off','A test CRM is available','Data access is approved','A fallback process exists']) + """</fieldset><p>One point per check. These are planning prompts, not benchmarks.</p><output id="rating" aria-live="polite"></output></section>"""
calc = '<form id="roi"><h2>Revenue leakage &amp; ROI</h2><p>Monthly missed deals × recovery probability × value per win gives potential sales. Only contribution after direct costs enters the return estimate.</p>' + ''.join(f'<label>{name}<input type="number" required min="0" max="{limit}" step="{step}"></label>' for name,limit,step in [('Missed opportunities per month',1000000,1),('Assumed chance of recovering a win (%)',100,'any'),('Sales per win (USD)',10000000,'any'),('Contribution margin (%)',100,'any'),('Monthly maintenance (USD)',1000000,'any'),('One-time build (USD)',1000000,'any')])+"""<button>Estimate first year</button><output id="model" aria-live="polite"></output><p>First-year ROI = (12 × monthly contribution − all year-one costs) ÷ all year-one costs. Excludes tax and timing effects. Estimates only.</p></form>"""
request = """<form id="request"><h2>Prepare your introduction</h2><p>Use business details only. Leave out client names, records and credentials.</p>
<label>Work email<input required type="email" maxlength="120"></label>
<label>Team<select><option>Automation agency</option><option>Consultancy</option><option>Service business</option></select></label>
<label>Workflow, CRM and monthly volume<input required maxlength="180"></label>
<label>Last failure and who owns it<input required maxlength="180"></label>
<label>Two possible times and time zone<input required maxlength="100"></label>
<label>How did you find us?<input maxlength="70"></label>
<label><input required type="checkbox">I agree to a reply about this request.</label>
<button>Prepare email</button><p id="draft" role="status"></p>
<p>Send from your email app to swapnilailabs@gmail.com. A time is reserved only after both sides confirm. No mailing list.</p></form>"""
pages = {
'': ('Implementation for agencies','Every inquiry needs <em>an owner.</em>','We build white-label n8n workflows for agencies. Route each inbound request to the right CRM owner, flag exceptions and see what still needs attention.',cta+' <a class="link" href="/case-studies/">See the tests ↓</a>',demo,cards(('Capture once','Match the source ID before creating a record. Keep repeats out of the queue.'),('Assign or flag','Route by an agreed rule. Missing details go to a person for review.'),('Check the result','Reconcile received, assigned and unresolved requests in one report.'))),
'solutions': ('SAL Solutions','Lead intake sprint','One form, one CRM, one accountable owner. Proposed delivery in ten business days after access and scope approval.',cta,'',cards(('Days 1–2 · Map','Agree on the failure to fix. Record baseline assignment time, exception count and ownership rules.'),('Days 3–7 · Build','Test duplicate protection, qualification rules, review-only follow-up drafts and a daily exception report in a sandbox.'),('Days 8–10 · Verify','Replay failures with the owner. Deliver logs, rollback instructions and a handover. Production requires sign-off.'))+'<p>Separate scope for migrations, paid tools, sensitive data, extra integrations and outbound messaging. No sales forecast is guaranteed.</p>'),
'partners': ('SAL Partners','Keep the client relationship.','You manage discovery and client communication. We scope, build and document one integration under your agreed delivery process.',book,'',cards(('Bring a brief','Tell us the trigger, destination, deadline and sign-off owner. Use fictional examples.'),('Review a test','Inspect field mapping, failure evidence and cost assumptions before approving a release.'),('Own the handoff','Receive the workflow, runbook and support options. We contact your customer only with written permission.'))),
'assessment': ('Free assessment','Is it worth automating?','Check pain and readiness separately. Run the numbers locally, then decide whether to discuss a sprint.',book,'','<div class="pair">'+scoring+calc+'</div>'),
'case-studies': ('Engineering portfolio','Break the happy path.','Three browser simulations using fictional requests. No client outcomes, real CRM writes or emails.',cta,demo,'<section class="pair"><article><h2>Missing owner</h2><p>Remove the routing rule. Does the inquiry disappear?</p><button id="orphan">Test missing owner</button><output id="hold"></output></article><article><h2>Timeout after write</h2><p>The CRM saved a record but never replied. Retry using the same ID.</p><button id="retry">Replay timeout</button><output id="result"></output></article></section>'),
'resources': ('Field tools','Test before you buy.','Start with a free opportunity scorecard, agency readiness check and revenue leakage calculator.',cta,'',cards(('Implementation checklist','Name the owner. Capture seven days of baseline data. Map fields and permissions. Test valid, duplicate and incomplete requests. Rehearse rollback before launch.'),('Agent readiness checklist','Restrict tools and spend. Isolate tenants. Deny unknown actions. Simulate a timeout. Test stop controls. Verify redacted logs and a human escalation path.'),('Free playbook','<a href="/academy/">Study the intake playbook</a> and adapt two published workflows.'))),
'academy': ('SAL Academy · Free','Trace one missed request.','Pick a week. Compare unique request IDs with CRM assignments. Separate duplicates, intentional exclusions and records that were never assigned.',cta,'',cards(('Build the baseline','Divide unique eligible requests assigned on time by all eligible requests. Leave the rate unknown for an empty week. Record median minutes to assignment.'),('Practice recovery','<a href="https://n8n.io/workflows/22742-recover-high-value-meetings-with-calendly-hubspot-openai-and-slack/">Meeting recovery</a> · Test a reschedule before enabling reminders. Cancel the old event and verify only one active task.'),('Practice review','<a href="https://n8n.io/workflows/24693-answer-security-questionnaires-with-openai-google-sheets-notion-and-slack/">Security questionnaires</a> · Use a fictional policy. Remove a source and check that unsupported answers go to review.'))+'<p>Run the same sample after your change. Review every difference with the operator. Expand only after exceptions reconcile.</p>'),
'founder': ('Founder','Swapnil Mandloi','I’m an AI automation engineer building Swapnil AI Labs in India. My first question for a team is simple. When a workflow fails, who finds out?',f'<a class="btn" href="{portfolio}">Explore my n8n work ↗</a>','','<p>I publish practical workflows and test what happens when a record is incomplete, a service times out or a teammate needs to take over.</p>'),
'book': ('Discovery','Bring one broken handoff.','We’ll review the last missed request, agree on a useful measure and check whether a small build makes sense.','',request,''),
'privacy': ('Privacy','Your inputs stay here.','The tools calculate in your browser. Preparing a draft passes details to your mail app only when you open the email link. Sending shares those details with our inbox for handling your inquiry.','','','<p>No advertising pixels or persistent analytics in this build. Hosting and email providers may process connection or delivery logs. Contact swapnilailabs@gmail.com to request correction or deletion. Do not submit sensitive information.</p>'),
'terms': ('Terms','Using these tools','Examples are synthetic and calculators use your assumptions. They do not predict results. A call request creates no contract.','','','<p>Delivery, fees, confidentiality, data permissions and support require a separate written agreement. External resources have their own terms.</p>')}
out.mkdir(exist_ok=True)
for asset in ['site.css','site.js']:
    copyfile(here/asset,out/asset)
def links(items):
    return ''.join(f'<a href="/{slug}/">{name}</a>' for slug,name in items.items())
urls = []
for slug,(tag,title,desc,action,side,body) in pages.items():
    dest = out/slug
    dest.mkdir(exist_ok=True)
    url = base+'/'+(slug+'/' if slug else '')
    urls.append(url)
    (dest/'index.html').write_text(f"""<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{tag} | Swapnil AI Labs</title><meta name="description" content="{desc}"><link rel="canonical" href="{url}"><link rel="stylesheet" href="/site.css"><script defer src="/site.js"></script><body>
<a class="skip" href="#content">Skip to content</a><header><a class="brand" href="/"><b>S</b>Swapnil AI Labs</a><nav>{links(nav)}</nav></header>
<main id="content"><div class="hero {'split' if side else ''}"><div><small>● &nbsp; {tag}</small><h1>{title}</h1><p>{desc}</p>{action}</div>{side}</div>{body}</main>
<footer>{links({'academy':'Academy','founder':'Founder','assessment':'Assessment','privacy':'Privacy','terms':'Terms'})}<a href="{portfolio}">n8n portfolio ↗</a></footer></body></html>""",encoding='utf8')
(out/'robots.txt').write_text('User-agent: *\nAllow: /\nSitemap: '+base+'/sitemap.xml\n')
(out/'sitemap.xml').write_text('<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">'+''.join('<url><loc>'+u+'</loc></url>' for u in urls)+'</urlset>')
