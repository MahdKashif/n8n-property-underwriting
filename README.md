# 🏠 n8n Property Underwriting Pipeline

**A real-estate lead goes in; about 15 seconds later an underwritten deal with an AI resale strategy is filed in Notion, with no manual steps.**

Real-estate wholesalers get a stream of seller leads and have to decide quickly which ones are worth an offer. Doing that by hand means looking up the neighbourhood, estimating repairs, running the 70% rule and writing a pitch for investor buyers. This pipeline does all of it automatically and files the result in a Notion deal board.

> **Stack:** n8n · US Census Geocoder + ACS · Gemini 3.5 Flash-Lite (structured output) · Notion · Docker · Google Forms (optional intake)

---

## 🧭 Architecture

```mermaid
flowchart LR
    A[Webhook<br/>header-token auth] --> B[WF1 Validate<br/>& Normalize]
    B -- invalid --> R1[[400 rejected<br/>+ reasons]]
    B --> C{Duplicate?<br/>Notion lookup}
    C -- yes --> R2[[200 duplicate<br/>+ existing page]]
    C -- no / lookup failed --> D[WF2 Enrich<br/>Census geocode + ACS]
    D --> E[WF3 Math Engine<br/>deterministic]
    E --> F[WF4 AI Strategy<br/>Gemini, structured JSON]
    F --> G[WF5 Notion Writer<br/>retry ×3]
    G --> R3[[200 received<br/>scores + risk flags<br/>+ savedToNotion]]

    D -. geocoder down / no match .-> D2[Enrichment Fallback]
    D -. ACS error / bad key .-> D3[ACS Fallback]
    F -. AI error / bad JSON .-> F2[Template strategy]
    G -. Notion down .-> G2[savedToNotion: false]
```

WF0 (Orchestrator) owns the webhook and chains WF1 to WF5 as sub-workflows. Each stage can be run, tested and replaced on its own.

---

## 🧠 Design decisions

| Decision | Why |
|---|---|
| **AI writes words, never numbers** | All money math (ARV, repairs, MAO, mortgage, score) is deterministic JavaScript in WF3. Gemini only writes the buyer strategy, and is given the risk flags and told not to invent figures. Offers must be auditable and reproducible. |
| **ARV never uses the asking price** | An earlier version averaged in `asking × 1.15`, so a higher asking price raised *our* max offer. ARV now comes from Census market data only. |
| **Only a High-confidence ARV can score above 70** | An unverified valuation should never produce a "buy" signal. It is better to miss a deal than to overpay. |
| **Outlier flag at 3× (tract median ÷ asking)** | Real wholesale buys run at about 50–65% of ARV, so 2× would flag good deals. Above 3×, the house is usually not typical for its tract (e.g. a small 1925 house in an expensive downtown tract) and needs real comps. |
| **Cheap checks before paid calls** | Validation and the duplicate check run before any Census or Gemini call. Duplicates return in about 1 s and use no quota. |
| **Every external dependency degrades, none blocks** | Each failure path emits the same data shape, so later stages never branch on what went wrong; they read `enrichmentConfidence`, `riskFlags` and `strategySource`. |
| **Notion failure never loses the result** | The caller always gets the underwriting. `savedToNotion` says whether persistence succeeded. |
| **Secrets live in n8n credentials, not workflow JSON** | The exported workflows in this repo contain no keys. The Gemini key goes in a header (`x-goog-api-key`), not the URL, so it never appears in logs. |
| **Webhook requires a token** | Without it, anyone with the URL could fill your CRM and spend your AI quota. |

---

## 🛡️ Failure handling (each path tested live)

| Failure | Behaviour |
|---|---|
| Invalid lead | `400 {"status":"rejected","error":"Validation failed: state must be a 2-letter code; ..."}`, no API calls made |
| Missing or wrong token | `403` |
| Duplicate lead (same Address + City/State) | `200 {"status":"duplicate","existingRunId":...,"existingPage":...}`; send `"force": true` to re-underwrite |
| Duplicate lookup fails (Notion down) | Lead is processed anyway; dedup never blocks intake |
| Census geocoder down or address not found | Enrichment Fallback: form data only, ARV confidence `Low`, risk flag added |
| ACS error or invalid Census key (returns HTML with 200) | ACS Fallback / HTML detection: confidence `Low` |
| Gemini error, rate limit or malformed JSON | Retries, then a deterministic template strategy (`Strategy source: fallback-template`) |
| Notion write fails | Retries ×3, then `200` with full underwriting and `savedToNotion: false` |

---

## 📐 Underwriting math (WF3)

| Metric | Formula |
|---|---|
| Repair estimate | $/sqft by condition (good $15, fair $35, poor $65) + age bump (+$4/8/15 past 15/30/50 yrs) × sqft |
| ARV estimate | Census ACS 5-year median home value for the property's tract. No market data: asking × 1.15, confidence `Low` |
| ARV confidence | `High` (live tract data) / `Medium` (outlier: median > 3× asking) / `Low` (no market data) |
| Max offer (MAO) | ARV × 70% − repairs, floored at 0 |
| Assignment offer | MAO − $10,000 wholesale fee |
| Monthly P&I | 20% down, 7%, 30 years, on the acquisition price |
| Deal score | 50 + (MAO − asking) / asking × 120, clamped 0–100. `Low` × 0.8; non-`High` capped at 70 |

Every deal stores `arvBasis`, `riskFlags` and the full `assumptions` object, and they appear in the Notion page under **Underwriting Notes**.

---

## ▶️ Example

```powershell
.\demo.ps1          # new lead, invalid lead, duplicate, missing token
```

```json
{
  "status": "received",
  "runId": "3456-kohr-blvd-43224-2026-12-08t13-47-37-590z",
  "address": "3456 Kohr Blvd",
  "dealScore": "78",
  "arvEstimate": "148600",
  "arvConfidence": "High",
  "riskFlags": [],
  "savedToNotion": true
}
```

The Notion page gets all 13 properties plus a body with **Underwriting Notes** (ARV basis, risk flags, assumptions, strategy source), **Marketing Summary**, **Target Buyers**, **Asset Highlights** and **Negotiation Points**.

---

## 🗂️ Repository

```
├── WF0 - Orchestrator.json           # Webhook (token auth), dedup, chains WF1–WF5, responses
├── WF1 - Validate & Normalize.json   # Validation, type coercion, runId
├── WF2 - Enrich (Census).json        # Geocode → FIPS → ACS, three same-shape exits
├── WF3 - Math Engine.json            # Deterministic underwriting + risk flags
├── WF4 - AI Strategy.json            # Gemini structured output + template fallback
├── WF5 - Notion Writer.json          # Deal page with retries
├── WF6 - Lead Intake Form.json       # Browser form → same pipeline, readable result page
├── docker-compose.yml                # n8n with persistent volume
├── demo.ps1                          # Demo / smoke test (all scenarios)
├── .env.example                      # Keys you need (copy to .env, never commit)
├── google-form-apps-script.js        # Optional Google Form → webhook bridge
├── code-nodes-explained.md           # Every Code node, with rationale
└── build_word_doc.py                 # Generates a Word write-up of the project
```

---

## 🚀 Setup

### 1. Run n8n

```bash
docker compose up -d        # http://localhost:5678, then complete owner setup
```

### 2. Get keys (all free)

| Service | Where | Notes |
|---|---|---|
| US Census | [api.census.gov/data/key_signup.html](https://api.census.gov/data/key_signup.html) | Click the **activation link** in the email, or the key is rejected |
| Gemini | [aistudio.google.com](https://aistudio.google.com) | |
| Notion | [notion.so/my-integrations](https://www.notion.so/my-integrations) | Enable **Read**, **Insert** and **Update content** |
| Webhook token | any random string | e.g. `openssl rand -hex 24` |

Copy `.env.example` to `.env` and fill it in (`.env` is gitignored).

### 3. Create four n8n credentials

| Credential name | Type | Field name | Value |
|---|---|---|---|
| `Census API key` | Query Auth | `key` | Census key |
| `Gemini API key` | Header Auth | `x-goog-api-key` | Gemini key |
| `Lead intake token` | Header Auth | `x-webhook-secret` | your webhook token |
| `Notion account` | Notion API | — | Notion integration token |

### 4. Notion database

Create a **Deal Pipeline** database and connect your integration to it (**⋯ → Connections**):

| Property | Type |
|---|---|
| Address | Title |
| City/State | Text |
| Asking Price, ARV Estimate, Repair Estimate, Est. Monthly Payment, Max Offer (MAO), Assignment Offer, Deal Score | Number |
| ARV Confidence | Select (High / Medium / Low) |
| Status | Select (New / Reviewed / Rejected) |
| Run ID | Text |
| Created | Date |

### 5. Import and publish

Import WF1 → WF5, then WF0 last (**Workflows → Import from file**). In WF0 (`Find Duplicate`) and WF5 (`Create Deal Page`), select your Notion credential and Deal Pipeline database. Check the credentials on `Webhook`, `ACS` and `Gemini Strategy`. Publish WF1–WF5, then WF0.

Sub-workflow triggers must keep these names: WF1/WF2 `Lead In`, WF3/WF4 `Math In`, WF5 `Deal In`.

### 6. Test

**In the browser (no terminal):** import and publish `WF6 - Lead Intake Form.json` (select the `Lead intake token` credential on its `Run Pipeline` node), then open **http://localhost:5678/form/lead-intake-form**, fill in the lead and click **Underwrite lead**. The result page shows the deal score, ARV, confidence and risk flags, or the duplicate link, or what to fix. The form calls the same token-protected webhook, so it gets identical validation, dedup and fallbacks.

**From PowerShell:**

```powershell
.\demo.ps1
```

or by hand:

```powershell
$body = @{ address="120 Maple Ave"; city="Columbus"; state="OH"; zip="43004"; beds=3; baths=2;
           sqft=1500; yearBuilt=2006; askingPrice=120000; condition="good"; notes="motivated seller" } | ConvertTo-Json
Invoke-RestMethod http://localhost:5678/webhook/lead-intake -Method Post -ContentType application/json `
  -Headers @{ "x-webhook-secret" = "<your token>" } -Body $body
```

---

## 📋 Lead data contract

| Field | Type | Required | Notes |
|---|---|---|---|
| address | string | ✅ | Street address |
| city | string | ✅ | |
| state | string | ✅ | 2-letter code (`OH`, not `Ohio`) |
| zip | string | ✅ | 5 digits |
| sqft | number | ✅ | Positive |
| yearBuilt | number | ✅ | 1800–2100 |
| askingPrice | number | ✅ | Positive; `"$250,000"` is coerced |
| beds, baths | number | ❌ | |
| condition | string | ❌ | `good` / `fair` / `poor` (missing: assumes fair + risk flag) |
| notes | string | ❌ | |
| force | boolean | ❌ | `true` skips the duplicate check |

---

## 🔌 Google Form intake (optional)

1. Create a Form with matching field titles (see `google-form-apps-script.js`)
2. **Extensions → Apps Script**: paste the script, then set `WEBHOOK_URL` and `SECRET` (your webhook token)
3. Expose n8n: `ngrok http 5678`
4. Add trigger **onFormSubmit → On form submit**

---

## 🐛 Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `403` on the webhook | Missing or wrong `x-webhook-secret` header | Match the `Lead intake token` credential |
| Production webhook `404 not registered` | WF0 not published | Publish WF0; after CLI changes, `docker restart n8n` |
| Referenced node doesn't exist | Trigger renamed | Restore the trigger names above |
| Census returns an "Invalid Key" page | Key not activated | Click the activation link in the signup email |
| Notion `object_not_found` | Integration not connected to the database | Database → ⋯ → Connections |
| Notion `403 restricted_resource` | Integration lacks Insert content | my-integrations → Capabilities |
| Gemini `model ... no longer available` | Model retired | Update the model in `Gemini Strategy`'s URL |
| `state must be 2-letter code` from the Form | Form title mismatch | Fix `getState()` aliases in Apps Script |

---

## ⚠️ Known limitations and next steps

| Limitation | Next step |
|---|---|
| ARV is a **tract-median proxy**, not sold comps; flagged when it looks unreliable, but still an estimate | Add a comps/AVM API (e.g. RentCast, ATTOM) as the primary ARV source, with Census as the fallback |
| The caller waits about 10–25 s (synchronous) | Return `202` after validation and dedup, and process asynchronously |
| Dedup is exact-text (`Maple Ave` ≠ `Maple Avenue`) and not race-safe | Key on the geocoder's standardized `matchedAddress` |
| Failed runs are visible only in n8n's execution list | n8n error workflow → Slack/email alert |
| Assumptions (7% rate, $10k fee) are hard-coded in WF3 | Move to a config source |
