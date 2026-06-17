# 🏠 n8n Property Underwriting Pipeline

An end-to-end automated underwriting system for real estate leads — built entirely in **n8n**. A property lead arrives via webhook or Google Form, gets validated, enriched with live US Census data, run through deterministic investment math, handed to Gemini AI for a resale strategy, and filed as a Notion deal page — all without a single manual step.

> **Stack:** n8n · US Census ACS · Gemini 2.5 Flash · Notion · Google Forms

---

## 🧠 What It Does

```
Webhook / Google Form
        │
        ▼
  WF1 — Validate & Normalize      ← Rejects bad data early, assigns runId
        │
        ▼
  WF2 — Enrich (Census ACS)       ← Geocodes address → pulls median home value,
        │                            income, population from free Census API
        ▼
  WF3 — Math Engine               ← Repair estimate, ARV, MAO (70% rule),
        │                            assignment offer, mortgage, deal score
        ▼
  WF4 — AI Strategy (Gemini)      ← Structured JSON resale strategy
        │                            with template fallback if AI fails
        ▼
  WF5 — Notion Writer             ← Creates Deal Pipeline page with
        │                            all numbers + full strategy body
        ▼
  WF0 — Orchestrator              ← Returns JSON confirmation:
                                     runId, dealScore, ARV, confidence
```

Bad data is rejected at WF1. API failures degrade gracefully. No manual steps.

---

## 📐 Underwriting Math (WF3)

All dollar figures are **deterministic formulas** — not AI guesses. Auditable and reproducible.

| Metric | Formula |
|---|---|
| Repair Estimate | $/sqft by condition (good: $15, fair: $35, poor: $65) + age bump × sqft |
| ARV Estimate | Average of Census regional median and askingPrice × 1.15 |
| ARV Confidence | High / Medium / Low based on Census data quality |
| Max Offer (MAO) | ARV × 70% − Repair Estimate |
| Assignment Offer | MAO − $10,000 wholesaler fee |
| Monthly P&I | 20% down, 7% rate, 30-year mortgage |
| Deal Score | 0–100 based on MAO vs asking price spread |

---

## 🗂️ Repository Structure

```
n8n-property-underwriting/
│
├── workflows/
│   ├── WF0 - Orchestrator.json           # Public webhook, chains WF1–WF5
│   ├── WF1 - Validate & Normalize.json   # Input validation, type coercion, runId
│   ├── WF2 - Enrich (Census).json        # Geocode → FIPS → ACS enrichment
│   ├── WF3 - Math Engine.json            # Deterministic underwriting formulas
│   ├── WF4 - AI Strategy.json            # Gemini structured JSON + fallback
│   └── WF5 - Notion Writer.json          # Creates Notion deal page
│
├── scripts/
│   ├── google-form-apps-script.js        # Google Form → webhook bridge
│   └── build_word_doc.py                 # Doc generation utility
│
├── docs/
│   └── README.md                         # Full build guide + troubleshooting
│
└── code-nodes-explained.md               # JavaScript for every Code node with rationale
```

---

## 🚀 Setup

### 1. Run n8n via Docker

```bash
docker run -d --name n8n \
  -p 5678:5678 \
  -v n8n_data:/home/node/.n8n \
  n8nio/n8n
```

Open `http://localhost:5678` and complete first-time setup.

### 2. Get API Keys

| Service | Cost | Link |
|---|---|---|
| US Census | Free | [api.census.gov/data/key_signup.html](https://api.census.gov/data/key_signup.html) |
| Gemini 2.5 Flash | Free tier | [aistudio.google.com](https://aistudio.google.com) |
| Notion | Free | [notion.so/my-integrations](https://www.notion.so/my-integrations) |

> ⚠️ Never commit API keys. Add them in n8n's credential manager or as environment variables.

### 3. Import Workflows

In n8n: **Workflows → Import from file** — import in this order:

1. `WF1 - Validate & Normalize.json`
2. `WF2 - Enrich (Census).json`
3. `WF3 - Math Engine.json`
4. `WF4 - AI Strategy.json`
5. `WF5 - Notion Writer.json`
6. `WF0 - Orchestrator.json` ← last

### 4. Replace API Key Placeholders

| Workflow | Placeholder | Location |
|---|---|---|
| WF2 | `YOUR_CENSUS_API_KEY` | ACS HTTP node → `key` query param |
| WF4 | `YOUR_GEMINI_API_KEY` | Gemini HTTP node → `key` query param |
| WF5 | — | Select your Notion credential + Deal Pipeline DB |

### 5. Name the Sub-workflow Triggers

| Workflow | Trigger name |
|---|---|
| WF1 | `Lead In` |
| WF2 | `Lead In` |
| WF3 | `Math In` |
| WF4 | `Math In` ← exact, WF4 references this by name |
| WF5 | `Deal In` |

### 6. Set Up Notion

Create a **Deal Pipeline** database with these properties:

| Property | Type |
|---|---|
| Address | Title |
| City/State | Text |
| Asking Price | Number |
| ARV Estimate | Number |
| ARV Confidence | Select (High / Medium / Low) |
| Repair Estimate | Number |
| Est. Monthly Payment | Number |
| Max Offer (MAO) | Number |
| Assignment Offer | Number |
| Deal Score | Number |
| Status | Select (New / Reviewed / Rejected) |
| Run ID | Text |
| Created | Date |

Then connect your Notion integration: database → **⋯ menu → Connections → Connect to** → select your integration.

### 7. Publish and Test

Publish WF1–WF5 first, then WF0. Test with:

```powershell
$body = @{
  address = "120 Maple Ave"; city = "Columbus"; state = "OH"; zip = "43004"
  beds = 3; baths = 2; sqft = 1500; yearBuilt = 2006
  askingPrice = 120000; condition = "good"; notes = "motivated seller"
} | ConvertTo-Json

Invoke-RestMethod -Uri "http://localhost:5678/webhook-test/lead-intake" `
  -Method Post -ContentType "application/json" -Body $body
```

**Expected response:**
```json
{
  "status": "received",
  "runId": "120-maple-ave-43004-2026-06-16t18-03-55z",
  "address": "120 Maple Ave",
  "dealScore": "72",
  "arvEstimate": "225900",
  "arvConfidence": "High"
}
```

---

## 📋 Lead Data Contract

| Field | Type | Required | Notes |
|---|---|---|---|
| address | string | ✅ | Street address |
| city | string | ✅ | |
| state | string | ✅ | 2-letter code only (`OH`, not `Ohio`) |
| zip | string | ✅ | 5 digits |
| sqft | number | ✅ | Positive |
| yearBuilt | number | ✅ | 1800–2100 |
| askingPrice | number | ✅ | Positive; `"$250,000"` is auto-coerced by WF1 |
| beds | number | ❌ | |
| baths | number | ❌ | |
| condition | string | ❌ | `good` / `fair` / `poor` |
| notes | string | ❌ | Free text |

---

## 🔌 Google Form Integration (Optional)

To use a Google Form as the intake UI instead of raw webhooks:

1. Create a Form with matching field names (see `docs/README.md` for the full list)
2. Open **Extensions → Apps Script** → paste `scripts/google-form-apps-script.js`
3. Expose n8n publicly with ngrok: `ngrok http 5678`
4. Set `WEBHOOK_URL` in the script to your ngrok URL
5. Add trigger: **onFormSubmit → On form submit**

---

## 🧩 Why Code Nodes?

Most n8n logic lives in built-in nodes (HTTP, IF, Set, Notion). Code nodes handle the five things that need real JavaScript:

| Problem | Why Code |
|---|---|
| Multi-field validation | One node to check, coerce, and throw a clear error |
| Census API parsing | Nested JSON + sentinel values (`-666666666`) need safe traversal |
| Deterministic investment math | ARV, MAO, mortgage, deal score need formulas and conditionals |
| AI fallback | Gemini can fail — Code guarantees a usable strategy object every time |
| Consistent output shape | WF2's 3 exit paths must all emit identical field names so WF3 never needs to branch |

Full JavaScript for every Code node with line-by-line rationale: `code-nodes-explained.md`

---

## 🐛 Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `state must be 2-letter code` | Google Form title mismatch | Fix `getState()` aliases in Apps Script |
| `askingPrice must be positive` | Form title mismatch | Match exact title `Asking price` |
| Referenced node doesn't exist | Trigger not named `Math In` | Rename trigger in WF3/WF4 |
| Empty webhook response | Respond reads WF5 output (Notion page) | Build Response node should reference `Call WF4` |
| `.join is not a function` | Missing strategy arrays from Gemini | Guard with `?? []` in Parse Strategy node |
| ACS returns HTML junk | Bad Census key (API returns 200 + HTML) | Shape Enrichment detects HTML and falls back automatically |
| `object not found` in Notion | Integration not connected to database | Connect via DB → ⋯ → Connections |
| Trigger names reset | Changed "Accept all data" setting | Re-rename triggers after changing this setting |
| ngrok 404 | ngrok URL changed on restart | Update `WEBHOOK_URL` in Apps Script |

---

## ⚠️ Known Limitations

- No deduplication — resubmitting the same address creates duplicate Notion pages
- ARV uses Census regional median, not live MLS comps
- ngrok required for Google Form demo (not suitable for production)
- No error-handler workflow — failed runs need manual inspection in n8n
- `dealScore` is returned as a string in the webhook response (cosmetic only)

---

## 📄 Documentation

| File | Contents |
|---|---|
| `docs/README.md` | Full build guide — API setup, Notion config, testing, troubleshooting |
| `code-nodes-explained.md` | Every Code node's JavaScript with rationale |
| `scripts/google-form-apps-script.js` | Google Form → webhook bridge |
