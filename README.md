# ThreatHive — Supply-Chain Attack Simulation & Automated Detector

Simulating modern package-registry attacks safely, and enforcing automated static risk detection inside CI/CD pipelines.

**Team ThreatHive — ESI-SBA, Cybersecurity Specialization**
Nemouchi Ilyes · Boutaleb Ouassim · Hadj Bouziane Walid

---

## 1. The Problem

Modern software depends on thousands of third-party packages, and package managers (npm, pip, etc.) run installer scripts automatically — before anyone reviews the code. A supply-chain attack doesn't break into a system directly: it poisons code a developer already trusts and installs voluntarily.

Real-world precedents this project is modeled on:

- **SolarWinds (2020)** — a compromised build pipeline shipped signed, malicious updates to ~18,000 organizations.
- **event-stream (2018)** — a maintainer-account takeover injected a targeted payload into a 2-million-download npm package.
- **xz-utils backdoor (2024)** — caught by human luck (a developer debugging SSH latency), not by automated tooling.

**Our objective:** build a working lab that simulates supply-chain attacks safely, and an automated detector that blocks malicious packages before installation — replacing human luck with repeatable CI/CD enforcement.

---

## 2. Architecture

```
Developer  --push/PR-->  GitHub  --triggers-->  GitHub Actions
                                                       |
                                                       v
                                         detector/ci_scan.py scans
                                         every package in scan-targets/
                                                       |
                                    +------------------+------------------+
                                    |                                     |
                              risk score < 4                        risk score >= 4
                                    |                                     |
                                    v                                     v
                         GitHub check: PASS (green)          GitHub check: FAIL (red)
                         merge allowed                        merge blocked
```

A second, local-network layer simulates the attack end-to-end on real machines:

```
Kali (attacker)                         Debian (victim)
-----------------                       -----------------
Verdaccio (local npm registry)  <--->   npm install <package>
publishes malicious package              --registry http://<kali-ip>:4873
                                               |
                                               v
                                   postinstall hook fires silently
                                   (proof-of-compromise marker file)

Optional hardened flow on the victim:
  safe-install.sh --> downloads package first, scans it with the
  same detector logic, and ONLY installs it if the risk score is low.
```

---

## 3. Repository Structure

```
supply-chain-project/
├── demo-malicious-pkg/          # "reqeusts" typosquat demo package (postinstall hook)
├── malicious-packages/          # 3 malicious demo packages for batch testing
│   ├── reqeusts/                #   typosquatting via postinstall hook
│   ├── internal-auth-utils/     #   dependency-confusion style (inflated version number)
│   └── stats-helper/            #   obfuscated base64 + eval() payload
├── detector/
│   ├── checks/
│   │   ├── name_similarity.py   # Levenshtein edit-distance vs. popular package names
│   │   └── script_analysis.py   # static scan of pre/postinstall hook scripts
│   ├── detector.py              # combines checks into a single risk score
│   ├── run_batch_test.py        # runs the detector across a folder of test packages
│   ├── ci_scan.py                # CI entry point — scans scan-targets/, exits non-zero on SUSPICIOUS
│   ├── safe_install.py          # pre-install guard: scans a package before npm installs it
│   └── eval_metrics.py          # computes precision / recall / F1 against a labeled test set
├── scan-targets/                # packages GitHub Actions scans on every push/PR
├── scripts/
│   ├── run_full_demo.sh          # victim-machine demo: unprotected install -> compromise -> protected install -> blocked
│   ├── run_cicd_demo.sh          # CI/CD demo: clean PR passes, malicious PR blocked
│   └── run_local_report.sh       # local detector report: single package + batch + full eval metrics
├── .github/workflows/
│   └── supply-chain-scan.yml     # GitHub Actions workflow — runs ci_scan.py on every push/PR
└── README.md
```

---

## 4. Detector Design

The detector is a static analyzer that scores a package on two independent signals:

| Check | What it looks for |
|---|---|
| **Name similarity** | Levenshtein edit distance between the package name and a list of popular packages (catches typosquats like `reqeusts` vs `requests`) |
| **Install-hook analysis** | Parses `package.json` for `preinstall`/`postinstall` hooks, then statically scans the referenced script for suspicious patterns: network modules (`require('http')`), shell execution (`child_process`), `eval()`, base64-decoded buffers, and `curl`/`wget` calls |

Each finding adds to a **risk score**. A package scoring **4 or higher** is flagged **SUSPICIOUS** and blocked (in CI, this means a non-zero exit code that fails the GitHub Actions check).

---

## 5. The Attack Lab

Three malicious demo packages, each exercising a different attack technique:

| Package | Technique |
|---|---|
| `reqeusts` | Typosquatting — one edit-distance away from `requests`, with a postinstall hook |
| `internal-auth-utils` | Dependency confusion — internal-sounding name with an inflated version number (`9.9.9`) to win over a real internal package |
| `stats-helper` | Obfuscation — base64-encoded payload executed via `eval()` |

Packages are published to a local **Verdaccio** registry (a private npm registry run on Kali) so the attack can be demonstrated safely, without touching the real npm registry.

---

## 6. CI/CD Enforcement

`.github/workflows/supply-chain-scan.yml` runs on every `push` and `pull_request` to `main`:

1. Checks out the code
2. Sets up Python and installs `python-Levenshtein`
3. Runs `detector/ci_scan.py` against everything in `scan-targets/`
4. Fails the build (and blocks the PR) if any package scores SUSPICIOUS

This mirrors a real DevSecOps gate: a malicious dependency never reaches `main`.

---

## 7. Evaluation Results

Evaluated against **20 real, popular npm packages** (axios, express, react, lodash, dotenv, etc.) plus the **3 malicious demo packages** above (23 total):

| Metric | Score |
|---|---|
| Precision | **1.00** (zero false positives — every real package passed cleanly) |
| Recall | **0.67** (caught typosquatting and obfuscation; missed dependency confusion) |
| F1-score | **0.80** |

**Known limitation:** dependency confusion requires comparing private vs. public registry indices — a single-package static scan structurally cannot see that context. This is an honest, documented gap, not an oversight.

### Comparison with GuardDog (DataDog's open-source scanner)

| Package | Category | ThreatHive | GuardDog |
|---|---|---|---|
| `reqeusts` | Typosquat demo | ✅ Flagged (SUSPICIOUS) | ❌ Missed |
| `dotenv` | Real benign package | ✅ Clean (0 FP) | ❌ False positive (filesystem read) |
| 19 popular packages | Real benign set | ✅ All clean | ✅ All clean |

Different heuristics create different blind spots — a reminder that static analysis always carries trade-offs, no single tool is a complete solution.

---

## 8. Running the Demos

All three scripts are self-resetting and safe to run repeatedly.

**On the victim machine (Debian) — unprotected vs. protected install:**
```bash
curl -o ~/run_full_demo.sh https://raw.githubusercontent.com/Lyes-10/supply-chain-detector/main/scripts/run_full_demo.sh
chmod +x ~/run_full_demo.sh
~/run_full_demo.sh
```

**On the attacker/CI machine (Kali) — CI/CD gate demo:**
```bash
~/supply-chain-project/run_cicd_demo.sh
```

**On the attacker machine (Kali) — local detector report:**
```bash
~/supply-chain-project/scripts/run_local_report.sh
```

---

## 9. Limitations & Honest Discussion

- **Registry context blindness** — dependency confusion needs multi-registry comparison, which a static single-package scan can't do.
- **Social engineering vectors** — maintainer takeovers (like `event-stream`) bypass code-only static rules entirely.
- **Heuristic evasion** — a determined adversary can obfuscate patterns past static regex matching.

---

## 10. Future Work

- Wire in `metadata_checks.py` (maintainer count, package age) to help close the dependency-confusion gap
- Extend support to PyPI packages (`setup.py` install hooks), not just npm
- Add a lightweight dashboard for scan history across multiple repos

---

## 11. Recommendations for Developers (from our findings)

- **Pin versions** — enforce deterministic lockfile dependencies
- **Scope namespaces** — isolate private registry packages from public ones
- **Audit metadata** — scrutinize low-download, low-trust upstream modules
- **Automate CI scans** — gate every pull request, not just code review

---

## License

Academic project — ESI-SBA, Cybersecurity Specialization. See repository for details.