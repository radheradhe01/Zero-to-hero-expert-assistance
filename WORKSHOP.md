# ☁️ Deploy Expert Assistant to Google Cloud

**Zero to Hero · GDG on Campus VCET**

By the end of this lab, **your own copy** of Expert Assistant runs on Google Cloud at a public HTTPS address that you can send to anyone. It includes login, tasks, notes, a calendar and document uploads.

```
 Browser ──HTTPS──► ea-web  (Cloud Run · Next.js)
                      │  /api/* is forwarded inside Google Cloud
                      ▼
                    ea-api  (Cloud Run · FastAPI) ──► MongoDB Atlas (free cluster: users, tasks, notes…)
                      │   ▲                     └──► Cloud Storage bucket (uploaded files)
                      │   └── MONGODB_URI, JWT key ◄── Secret Manager
 Cloud Shell ──docker build/push──► Artifact Registry ──► Cloud Run
```

You'll use two websites: **Google Cloud** (where the app runs, paid for by your $5 credit) and **MongoDB Atlas** (the database, on its free tier). Everything else happens in **Cloud Shell**, a free Linux terminal in your browser.

**What you need:** a laptop with Chrome, a personal Gmail account and your phone (for sign-up checks). **Nothing has to be installed**: Cloud Shell already has Docker, Python, Node and git. If you *do* have Python and Node on your laptop, you can also run the app there (Checkpoint 2b).

| Where the app runs | Database | When |
|---|---|---|
| **Your laptop** (optional) | Local MongoDB, installed automatically, or your Atlas cluster | Checkpoint 2b |
| **Cloud Shell** | Local MongoDB in Docker | Checkpoint 2a |
| **Google Cloud Run** (the goal) | MongoDB Atlas | Checkpoints 3–9 |

| # | Checkpoint | ⏱ |
|---|---|---|
| 0 | Credit redeemed, project created, Cloud Shell open | 10 min |
| 1 | Free MongoDB Atlas database | 10 min |
| 2 | Code in Cloud Shell, app running locally (+ optional on your laptop) | 10 min |
| 3 | Project set up: APIs, registry, bucket, identities | 5 min |
| 4 | Secrets stored in Secret Manager | 5 min |
| 5 | **API live on Cloud Run** | 10 min |
| 6 | **Website live: your shareable URL** 🎉 | 10 min |
| 7 | End-to-end test | 2 min |
| 8 | Budget alert + cost check | 5 min |
| 9 | Logs, scaling and rollback | 10 min |

**Stuck?** Post your **checkpoint number** and the **exact error text** in the WhatsApp group.

**👀 See it for yourself.** Every checkpoint ends with a *See it* list: where in the Google Cloud Console (or Atlas) the thing you just created shows up. From Checkpoint 3 on you can also run one read-only command that checks everything so far and prints a clickable Console link for each item. It changes nothing and never shows secret values:

```bash
./deploy/08-show-proof.sh
```

---

## Checkpoint 0 · Credit, project, Cloud Shell

1. Use a **personal Gmail account**, not your college account. College accounts are often blocked by their organisation's policies. You must be 18+ to use Cloud Shell; otherwise, pair up with a friend.
2. Open the **credit promo-code link** the organisers post in the **WhatsApp group**, sign in with that same personal Gmail, and accept it. This creates a *billing account* holding your $5. **You never need a card.** If any screen asks for a card, UPI or a "free trial" upgrade, **stop and call a mentor**.
3. Open <https://console.cloud.google.com/projectcreate> and create a project named `expert-<your-roll-no>`. **Copy the Project ID** shown under the name. It may differ from the name.
4. Go to **☰ → Billing → Link a billing account** and choose the account **the credit created**. If you also see an older billing account (for example from an earlier free trial with your card), do **not** pick it.
5. Click the **Cloud Shell** icon `>_` at the top right, then **Authorize** when asked.

```bash
gcloud config set project YOUR_PROJECT_ID
```

✅ `gcloud config list` shows your project.

👀 **See it**
- Top bar of the Console: the project picker shows `expert-<your-roll-no>`. Home → **Dashboard** shows the Project ID.
- ☰ → **Billing** → *Credits*: your $5 credit and how much is left. *Account management* shows your project linked to it.
- In Cloud Shell: `gcloud billing projects describe $(gcloud config get-value project)` prints `billingEnabled: true`.

⚠️ **Common issues**
- *Promo link says "already redeemed" or "not eligible"*: you are signed in with a different Gmail, or that Gmail already used a credit. Switch account (top right avatar) or call a mentor.
- *No "Link a billing account" option*: the credit hasn't finished creating its billing account. Wait a minute and refresh.
- *Cloud Shell asks to **Authorize** again*: normal, click Authorize. It asks once per session.
- *Cloud Shell says "You must be 18+" or won't start*: pair with a friend and use their screen.

---

## Checkpoint 1 · Free MongoDB Atlas database

The app stores users, tasks and notes in MongoDB. Atlas gives you a **free cluster forever**, with no card needed.

1. Go to <https://www.mongodb.com/cloud/atlas/register> and choose **Sign up with Google** (the same Gmail is easiest).
2. Create a cluster:
   - Choose the **Free** tier (it may be labelled *M0*).
   - **Provider:** Google Cloud.
   - **Region:** *Mumbai (asia-south1)* if it shows the **FREE** label; otherwise the nearest region that does.
   - Keep the name `Cluster0` and click **Create Deployment**.
3. **Database user** (the "Connect to Cluster0" pop-up):
   - Username: `eaadmin`.
   - Click **Autogenerate Secure Password** and **copy it somewhere safe now**. Autogenerated passwords use only letters and numbers, which is what we want: `@ : / ?` in a password break the connection string.
   - Click **Create Database User**.
4. **Network access:** go to *Security → Network Access → Add IP Address → **Allow access from anywhere*** (`0.0.0.0/0`) → Confirm.
   *Why:* Cloud Run has no fixed IP address. The database is still protected by the user and password.
5. **Connection string:** go to *Database → Connect → Drivers* (Python), copy the string, and replace `<db_password>` with your password. It looks like:
   ```
   mongodb+srv://eaadmin:YourPassword123@cluster0.abcde.mongodb.net/?retryWrites=true&w=majority&appName=Cluster0
   ```
   **Don't paste it anywhere except into the script in Checkpoint 4.** It is a password.

✅ Atlas shows your cluster as *Active*, and you have the connection string ready.

👀 **See it** (in Atlas)
- **Database → Clusters**: `Cluster0` with a green *Active* dot (takes 1–3 minutes after creating).
- **Security → Database Access**: user `eaadmin`.
- **Security → Network Access**: `0.0.0.0/0 (includes your current IP address)`, status *Active*.
- **Database → Browse Collections**: empty for now. Your app's data appears here from Checkpoint 5.

⚠️ **Common issues**
- *No Free tier in Mumbai*: pick any region with the **FREE** label; it works the same, just a little farther away.
- *Lost the password*: Database Access → `eaadmin` → **Edit** → *Autogenerate* again → **Update User**, and use the new one.
- *The string still contains `<db_password>`*: replace the whole thing **including the `< >`** with your password.

---

## Checkpoint 2 · Get the code and run it locally

### 2a · In Cloud Shell (everyone)

You need the code in Cloud Shell for the deploy steps, so everyone does this part. In **Cloud Shell**:

```bash
git clone -b cloud_Workshop_Day3 https://github.com/radheradhe01/Zero-to-hero-expert-assistance.git
cd Zero-to-hero-expert-assistance
```

Keep the `-b cloud_Workshop_Day3` part: the deploy scripts live on that branch.

Run the whole app inside Cloud Shell. This uses a throwaway local database, not Atlas yet:

```bash
docker compose up --build
```

When the logs settle, click **Web Preview (👁) → Change port → 3000 → Change and Preview**. Click **Account → Register**, create a user and add a task. Press `Ctrl+C` in the terminal to stop.

💡 The same containers you just ran are what Cloud Run will run. "Works on my machine" becomes "works everywhere".

✅ You registered and added a task in the preview.

👀 **See it**
- In a **second** Cloud Shell tab (`+`), while it runs: `docker compose ps` lists `mongo`, `api` and `web` as *running*; `docker images` lists the images you just built.
- The preview tab's address ends in `…cloudshell.dev`: that is Cloud Shell forwarding port 3000 to you.

⚠️ **Common issues**
- *Preview shows "Couldn't connect" / 502*: the website is still building. Wait for `Ready` in the logs, then refresh.
- *Preview is blank or loops at sign-in*: incognito windows and strict tracker blockers break Web Preview. Use a normal Chrome window.
- *`port is already allocated`*: an earlier run is still up. `docker compose down`, then try again.
- *`no space left on device`*: `docker system prune -af`, then try again (Cloud Shell has 5 GB).

### 2b · On your own laptop (optional)

Only if your laptop has **Python 3.10+** and **Node.js 20.19+**. No Docker, MongoDB or git needed. Not sure? Skip this part: 2a already ran the app.

1. Download the code as a ZIP: <https://github.com/radheradhe01/Zero-to-hero-expert-assistance/archive/refs/heads/cloud_Workshop_Day3.zip>, then unzip it.
2. Open a terminal **inside the `local` folder** of what you unzipped:
   - **Windows:** open the `local` folder in File Explorer, click the address bar, type `cmd`, press Enter.
   - **macOS:** open Terminal, type `cd ` (with a space), drag the `local` folder onto the window, press Enter.
3. Run:
   ```bash
   npm install
   npm start
   ```
   The first run takes a few minutes: it creates a Python environment, installs packages and **downloads MongoDB for you** (~100 MB). Later runs start in seconds.
4. When you see **🎉 Expert Assistant is running**, open <http://localhost:3000> and register. Press `Ctrl+C` to stop everything.

Your local data is kept in `local/.data` between runs. **To use your Atlas database instead** of the local one, create a file `backend/.env` containing one line, `MONGODB_URI=` followed by your Atlas connection string, and run `npm start` again.

✅ (optional) The app runs on <http://localhost:3000>.

👀 **See it**
- The terminal prints which database it is using (*local* or *Atlas*) and the two addresses.
- <http://localhost:8000/docs>: the API's own page, listing every endpoint.
- The folder `local/.data/db` holds your local database files.

⚠️ **Common issues** are in the *Laptop (2b)* rows of 🧯 Troubleshooting at the bottom.

---

## Checkpoint 3 · Set up the project

```bash
./deploy/01-setup-project.sh
```

Read the script while it runs. Every step has a reason:

| Step | Why |
|---|---|
| Checks billing | Cloud Run needs a billing account, even inside the free tier |
| Enables 9 APIs | Every Google Cloud service is off until you switch it on |
| Turns paid image scanning off | It is billed per image, and we don't need it today |
| **Artifact Registry** repo + cleanup policy | A private store for your images. It keeps only the 2 newest, so storage stays free |
| `ea-runtime` and `ea-web` **service accounts** | Each service gets its own identity with only the access it needs. The web service gets **none** |
| Private **Cloud Storage bucket** | A container's disk is wiped when it stops, so uploaded files must live in a bucket |

✅ It ends with "🎉 Setup done".

👀 **See it**
- ☰ → **APIs & Services → Enabled APIs**: Cloud Run, Artifact Registry, Secret Manager, Cloud Storage and more.
- ☰ → **Artifact Registry**: repository `expert-assistant` (empty for now). Open it → **Cleanup policies**: *keep-newest-2*.
- ☰ → **IAM & Admin → Service Accounts**: `ea-runtime` and `ea-web`.
- ☰ → **Cloud Storage → Buckets**: `<project>-ea-uploads`, *Public access: Not public*. Its **Permissions** tab shows `ea-runtime` as *Storage Object User*.
- Or all at once: `./deploy/08-show-proof.sh`

⚠️ **Common issues**
- *`PERMISSION_DENIED … has not been used in project … or it is disabled`*: APIs need about a minute after enabling. Wait, re-run `01` (safe to re-run).
- *`Billing account … is closed` / `not in good standing`*: the credit's billing account is not the one linked, or the credit expired. Checkpoint 0, step 4.
- *Bucket name already taken*: someone else owns that name worldwide. Run `BUCKET=<project>-ea-uploads-2 ./deploy/01-setup-project.sh` and use the same `BUCKET=…` in front of `03`.

---

## Checkpoint 4 · Lock the secrets in Secret Manager

```bash
./deploy/02-create-secrets.sh
```

Paste the Atlas connection string when asked. Input is hidden, so nothing appears as you paste. The script then **tests the connection to Atlas** (about 10 s) and only stores the string if it works; if not, it tells you exactly what to fix in Atlas. It also **generates a random key** that signs login sessions. You never see it.

🔐 Neither secret ever touches your code, the container image or GitHub. Only `ea-runtime` can read them.

✅ `gcloud secrets list` shows `mongodb-uri` and `jwt-secret-key`.

👀 **See it**
- ☰ → **Security → Secret Manager**: the two secrets, each with **1** enabled version. Open one → **Permissions**: only `ea-runtime` has *Secret Manager Secret Accessor*.
- **Don't click "View secret value"** with someone watching your screen: it is your database password.

⚠️ **Common issues**
- *`That doesn't look like an Atlas connection string`*: copy it again from Atlas (Checkpoint 1, step 5). It must start with `mongodb+srv://`.
- *Pasted the wrong string*: just run `02` again. It adds a new version and removes the old one.

---

## Checkpoint 5 · Deploy the API to Cloud Run

```bash
./deploy/03-deploy-api.sh
```

This builds the FastAPI image, pushes it to Artifact Registry and deploys it. Look at the flags in the script:

```text
--min-instances 0      scales to zero: no traffic, no bill
--max-instances 2      can never run away with your credit
--service-account      runs as ea-runtime (least privilege)
--set-secrets          Atlas string + login key injected from Secret Manager
--add-volume           the bucket shows up as the folder /mnt/uploads
```

The script ends by calling `/api/health`, which **pings your Atlas database**. Open the printed `…/docs` link to see every endpoint of the API.

✅ You see `{"status":"ok","database":"connected"}`.

👀 **See it**
- ☰ → **Artifact Registry → expert-assistant**: an `api` image, tagged with the git commit and time.
- ☰ → **Cloud Run**: `ea-api` with a green tick. Open it:
  - **Revisions**: `ea-api-00001-…` serving 100%. Click it → *Containers* shows Variables, **Secrets** (`MONGODB_URI`, `JWT_SECRET_KEY` from Secret Manager), and **Volumes** (`/mnt/uploads` → your bucket).
  - **Logs**: `Application startup complete` and the `GET /api/health 200` the script just made.
- **Atlas → Browse Collections**: database `expert_assistant` with a `users` collection now exists. The API created it (and a unique email index) when it started.

⚠️ **Common issues**
- *`unauthorized` / `denied` on `docker push`*: run `gcloud auth configure-docker asia-south1-docker.pkg.dev --quiet`, then re-run `03`.
- *`Container failed to start and listen on the port`*: almost always Atlas. See 🧯 Troubleshooting. The **Logs** tab shows the real error.
- *Health check prints `500` or `503`*: the API runs but can't reach Atlas: Network Access `0.0.0.0/0`, password, cluster *Active*.
- *Cloud Shell disconnected mid-build*: re-open, `cd Zero-to-hero-expert-assistance`, run `03` again.

---

## Checkpoint 6 · Deploy the website

```bash
./deploy/04-deploy-web.sh
```

- A **multi-stage Dockerfile** builds Next.js with all its tooling, then ships only the small standalone server.
- The website forwards `/api/*` to your API **inside Google Cloud**, so the browser only ever talks to one address. That is what lets the secure login cookie work.

Open the printed URL. **Account → Register**, then try Tasks, Notes, Calendar and an upload on the AI Assistant page. **Send the link to a friend: it's on the internet now.** 🎉

✅ You can register, log in and add a task on your `…run.app` URL.

👀 **See it**
- ☰ → **Cloud Run**: two services, `ea-api` and `ea-web`. **Artifact Registry** now has `api` and `web` images.
- **Atlas → Browse Collections → expert_assistant**: `users` has your account (the password is stored only as a `password_hash`, never in plain text). `tasks`, `notes`, `events` appear as soon as you add one.
- Upload a file on the AI Assistant page, then ☰ → **Cloud Storage → `<project>-ea-uploads`**: a folder named with your user id, holding your file.
- Browser DevTools (F12) → **Application → Cookies**: an `access_token` cookie marked *HttpOnly* and *Secure*.

⚠️ **Common issues**
- *Login does nothing / 401 on every page*: re-run `04`. The web image must be built after the API exists.
- *`Application error: a client-side exception`*: hard-refresh (`Ctrl+Shift+R`). If it stays, check `ea-web` → **Logs**.
- *Friend gets "403 Forbidden"*: the service isn't public. Re-run `04` (it sets `--allow-unauthenticated`); on a college account, use a personal Gmail project.

---

## Checkpoint 7 · End-to-end test

```bash
./deploy/05-smoke-test.sh
```

It does what a browser does, through your public URL: register, log in, create a task, note and event, upload a file, and log out. It leaves one `smoke-…@example.com` test user in your database.

✅ "12 checks passed".

👀 **See it**
- **Atlas → users**: a `smoke-…@example.com` user. Its `tasks`, `notes` and `events` hold *Smoke task*, *Smoke note*, *Smoke event*.
- **Cloud Storage → your bucket**: a new folder with `…_smoke.txt` inside.
- **Cloud Run → ea-web → Logs** and **ea-api → Logs**: the same 12 requests, one by one.

⚠️ **Common issues**
- *A check fails with `000`*: no network from Cloud Shell to the URL for a moment. Run it again.
- *Fails at "Upload a document" (500)*: bucket permission. Re-run `01`, then `03`, then `05`.

---

## Checkpoint 8 · Budget alert and cost check

```bash
./deploy/06-budget-alert.sh
./deploy/07-cost-check.sh
```

You'll get emails at 25%, 50%, 90% and 100% of your credit. ⚠️ **A budget alerts you; it does not stop spending.** Your real brakes are scale-to-zero, `--max-instances` and the registry cleanup policy.

✅ The cost check ends with `0 to fix`.

👀 **See it**
- ☰ → **Billing → Budgets & alerts**: `expert-assistant-<project>` with thresholds 25/50/90/100%.
- ☰ → **Billing → Reports**: spend per service (expect ₹0 / $0.00 or a few cents; it updates a few hours late).
- ☰ → **Billing → Credits**: the $5 and what is left.

⚠️ **Common issues**
- *`PERMISSION_DENIED` creating the budget*: your Gmail must be *Billing Account Administrator*. It is, if the credit was redeemed with that same Gmail; otherwise skip `06` and set an alert in the Console.
- *Reports show nothing*: normal on day one. Billing data arrives hours later.

---

## Checkpoint 9 · Operate it like production

**Logs.** Every request is logged. Use the console (☰ → Cloud Run → `ea-api` → **Logs**) or Cloud Shell:

```bash
gcloud run services logs read ea-api --region asia-south1 --limit 20
```

**Scaling.** Open **Cloud Run → ea-api → Metrics → Container instance count**, then send a burst of requests:

```bash
API=$(gcloud run services describe ea-api --region asia-south1 --format='value(status.url)')
seq 1500 | xargs -P 40 -I{} curl -s -o /dev/null -w '%{http_code}\n' "$API/openapi.json" | sort | uniq -c
```

It grows to at most 2 instances, then shrinks back to **0** a few minutes later.

**Revisions and rollback.** Every deploy creates an immutable revision.

```bash
gcloud run revisions list --service ea-api --region asia-south1
gcloud run services update ea-api --region asia-south1 --update-env-vars ACCESS_TOKEN_EXPIRE_MINUTES=5   # "a bad change"
gcloud run services update-traffic ea-api --region asia-south1 --to-revisions PREVIOUS_REVISION_NAME=100   # instant rollback
```

✅ `revisions list` shows the traffic back on the old revision.

**Ship a change.** Edit something visible, for example `title:` in `frontend/app/layout.tsx`, then run `./deploy/04-deploy-web.sh` again. Your change is live a couple of minutes later.

👀 **See it**
- ☰ → **Logging → Logs Explorer**: every request of both services in one place. Filter by *Cloud Run Revision → ea-api*.
- **Cloud Run → ea-api → Metrics**: *Container instance count* rises to at most 2 during the burst, then falls to 0.
- **Cloud Run → ea-api → Revisions**: the traffic column shows which revision serves 100%.
- After shipping a change: the new title in the browser tab, a new `web` image in Artifact Registry, and a new `ea-web` revision.

⚠️ **Common issues**
- *Metrics graph is empty*: it lags 1–3 minutes. Wait and refresh.
- *Burst shows some `429`*: that's the `--max-instances 2` brake working. Expected.
- *`update-traffic` says the revision doesn't exist*: copy the exact name from `revisions list`.

---

## 🧯 Troubleshooting

| Error | Fix |
|---|---|
| `No project selected` | `gcloud config set project YOUR_PROJECT_ID` |
| `Billing is not enabled` | ☰ → Billing → link the **credit's** billing account to this project |
| `PERMISSION_DENIED` right after enabling APIs, or `service account … does not exist` | APIs and IAM take about a minute to activate. Wait, then re-run the same script (all scripts are safe to re-run) |
| `--allow-unauthenticated` fails with an org-policy error | You're on a college Workspace account. Use a personal Gmail project |
| Deploy fails: *container failed to start and listen on port 8080* | The API couldn't reach Atlas. Check: (1) Network Access includes `0.0.0.0/0`, (2) the password in the string is right and has no `<>`, (3) the cluster is *Active*. Fix it, run `02` again, then `03` |
| `ServerSelectionTimeoutError` / `bad auth` in logs | Same as above: a wrong password or IP access list. `02` lets you paste a corrected string |
| Website loads but login does nothing / 401 everywhere | Re-run `04-deploy-web.sh`. The web image must be built **after** the API exists |
| Upload fails with 500 | Re-run `01` (bucket permission), then `03` |
| `docker: permission denied` / no daemon | The scripts fall back to Cloud Build automatically |
| `02` says *Atlas rejected the username or password* / *Atlas did not answer* | Do what it prints (new password, or Network Access → `0.0.0.0/0`), then run `02` again. Nothing was stored |
| `03` says *The API did not start* or *health check fails (HTTP 503)* | It read the API's logs: follow the fix it prints, then run `03` again |
| `04` build fails: `Can't resolve '@vercel/turbopack-next/internal/font/google/font'` | Your copy is older than the font fix: `git pull`, then run `04` again |
| A script stops right after *Pushing* with no message | Your copy is older than the fix: `git pull`, then run the script again |
| Any screen asks for a card | **Stop.** Don't enter one. Call a mentor |
| Cloud Shell disconnected | Re-open it, `cd Zero-to-hero-expert-assistance`. Your files are kept |
| Cloud Shell: *Authorize Cloud Shell* pop-up | Click **Authorize**. It appears once per session when a command needs your account |
| `./deploy/…: Permission denied` | Run it as `bash deploy/03-deploy-api.sh` (or `chmod +x deploy/*.sh` once) |
| `No such file or directory: ./deploy/…` | You're not in the code folder: `cd ~/Zero-to-hero-expert-assistance` |
| `docker push`: `unauthorized` / `denied` | `gcloud auth configure-docker asia-south1-docker.pkg.dev --quiet`, then re-run the script |
| Atlas `bad auth : authentication failed` | Wrong password in the string, or `<` `>` left in. Reset the password in Atlas, run `02`, then `03` |
| `Quota exceeded` / `RESOURCE_EXHAUSTED` | Wait 1 minute and re-run. If it repeats, call a mentor |
| **Laptop (2b), Windows:** `npm : running scripts is disabled on this system` | You're in PowerShell. Type `cmd`, press Enter, then run the commands again |
| **Laptop (2b), Windows:** a Firewall pop-up for Node or Python | Either button works: the app only listens on your own computer |
| **Laptop (2b), macOS:** pop-up "install command line developer tools" | Click **Cancel** and install Python from python.org instead (that pop-up means macOS has no real Python) |
| **Laptop (2b):** `Failed to fetch font` / Google Fonts errors | A restricted network blocks fonts.googleapis.com. Use a phone hotspot for the first start |
| **Laptop (2b):** `Python 3.10 or newer not found` | Install Python 3.12 from python.org (Windows: tick **Add python.exe to PATH**), open a **new** terminal. On Windows, if `python` opens the Microsoft Store, install from python.org instead |
| **Laptop (2b):** `Node.js … is too old` | Install the LTS version from nodejs.org, open a **new** terminal |
| **Laptop (2b):** `Port 3000/8000 is already in use` | An earlier run is still open. Close that terminal (or `Ctrl+C` in it) and try again |
| **Laptop (2b):** stuck at "Starting a local MongoDB" | The first run downloads ~100 MB. Wait, or check your internet. A college network may block it: use a phone hotspot, or use Atlas via `backend/.env` |

Logs for any failure: `gcloud run services logs read ea-api --region asia-south1 --limit 50`

---

## 💸 Will this cost me anything?

**No.** The credit's billing account has no card on it, so nothing can ever be charged to you. The worst case is that the app pauses when the $5 runs out. The lab is designed to use cents, not dollars:

| Service | Free allowance | What the lab uses |
|---|---|---|
| Cloud Shell | Free, 50 h/week | ~2 h |
| Cloud Run (request-based, scale to zero) | 2M requests, 180K vCPU-s, 360K GiB-s per month | A few thousand requests |
| Artifact Registry | 0.5 GB storage | ~300 MB (cleanup keeps 2 images per app) |
| Secret Manager | 6 active versions, 10K accesses | 2 versions |
| Cloud Storage (uploads) | Free tier is US regions only; Mumbai costs ~$0.02/GB/month | A few MB → a fraction of a cent |
| Cloud Logging | 50 GiB / project | A few MB |
| Cloud Build (fallback only) | 2,500 build-minutes | 0 if Docker works in Cloud Shell |
| **MongoDB Atlas** Free cluster | 512 MB, free forever, separate from Google | A few KB |

Things that **would** cost money, so **don't**: setting `--min-instances` above 0 and leaving it, turning on Container/On-Demand Scanning, or upgrading the Atlas cluster.

## 🧹 After the event

Idle Cloud Run services cost nothing. If you're done:

```bash
./deploy/99-cleanup.sh          # services, images, secrets
./deploy/99-cleanup.sh --all    # + uploaded files bucket and service accounts
```

Then delete the Atlas cluster in Atlas if you don't want it any more.

---

<details>
<summary><b>For organisers: before the event</b></summary>

1. Run `./deploy/08-show-proof.sh` on the projector after each checkpoint: it shows everyone what was created and where to click to see it.
1. Participants clone `radheradhe01/Zero-to-hero-expert-assistance`, branch `cloud_Workshop_Day3`. Keep that repo public, don't rename or delete the branch, and keep the `git clone -b …` line in Checkpoint 2 matching it if either ever changes.
2. The credit promo-code link reaches participants through the WhatsApp group: post it there at the start of Checkpoint 0, together with the link to this guide.
3. Do one full dry run on a fresh project with a credit promo code: Checkpoints 0–8 take about 60–70 minutes for a first-timer.
4. Atlas sometimes changes its sign-up screens. Re-check Checkpoint 1 the week before.
5. Have mentors run `./deploy/07-cost-check.sh` on any laptop where someone is worried about cost.
6. Run it locally on your own machine: `cd local && npm install && npm start` (Python + Node only), or `docker compose up --build` if you have Docker. Then open <http://localhost:3000>.
7. Test 2b on at least one **Windows** laptop before the event: the local runner was tested on macOS only.
</details>
