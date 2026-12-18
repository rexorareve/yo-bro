# Oracle Always-Free VM launcher

Scheduled GitHub Action that tries to launch an Oracle Cloud **Ampere A1** VM
(`2 OCPU / 12 GB`) into an existing VCN/subnet, and exits quietly when the
region reports *out of host capacity*.

## How it works
- Runs every 30 minutes (`.github/workflows/oracle-try-launch.yml`)
- Checks whether an instance named `rexorareve-oci` already exists (idempotent — never creates duplicates)
- Attempts one launch; on `Out of host capacity` it exits 0 and waits for the next run
- All credentials come from **encrypted repository secrets** — nothing is stored in the code

## Required secrets
| Secret | Purpose |
|---|---|
| `OCI_USER_OCID` | OCI API user |
| `OCI_FINGERPRINT` | API key fingerprint |
| `OCI_TENANCY_OCID` | Tenancy |
| `OCI_REGION` | Region, e.g. `ap-hyderabad-1` |
| `OCI_API_KEY` | Private key (PEM, full content) |
| `OCI_SUBNET_ID` | Target subnet |
| `OCI_IMAGE_ID` | Ubuntu 24.04 aarch64 image |
| `SSH_PUBLIC_KEY` | Public key injected into the instance |

## Disable
Actions tab → workflow → `...` → **Disable workflow**.
