# ci-runner

Run your GitHub Actions macOS jobs, and optionally your Linux jobs, on your own Mac. Each job gets a fresh virtual machine, and the VM is deleted when the job ends.

ci-runner is a menu bar app for Apple silicon Macs. It downloads a macOS image with Xcode and watches your repositories. When a job is waiting, it registers a one-time runner, starts a VM for that job, and removes the VM afterwards. GitHub doesn't charge for self-hosted runners, so these jobs no longer use paid macOS minutes. Turn on Linux jobs and it runs those too, in arm64 Ubuntu VMs.

- **A clean machine every time.** A job can't see what an earlier job left behind, or the files and keychain of the Mac it runs on.
- **No setup per repository.** Connect an organization or a personal account once. Every private repository with a workflow can use the runner, including new ones.
- **The Mac works only when there's a job.** A VM starts only when a job is waiting for one. A busy Mac (short on memory or CPU, and optionally on battery or in use) skips jobs so another Mac can take them.
- **Several Macs can share the queue.** Run the app on more than one Mac with the same account and label, and they split the jobs.
- **It updates itself.** The app checks for new releases, verifies the signature, and installs between jobs.

## Contents

- [Requirements](#requirements)
- [Install](#install)
- [Connect to GitHub](#connect-to-github)
- [Use it in a workflow](#use-it-in-a-workflow)
- [How it works](#how-it-works)
- [Sharing jobs between Macs](#sharing-jobs-between-macs)
- [The app](#the-app)
- [Updates](#updates)
- [Security](#security)
- [Configuration](#configuration)
- [Troubleshooting](#troubleshooting)
- [Development](#development)
- [License](#license)

## Requirements

- A Mac with Apple silicon, running macOS 14 or later. ci-runner is developed and tested on macOS 27.
- 120 GB of free disk space. The base image is a 77 GB download.
- Enough free memory for one VM: 16 GB by default, adjustable in the settings.
- A GitHub organization or personal account with private repositories.

## Install

1. Download `ci-runner-<version>.zip` from [Releases](https://github.com/raumlabs/ci-runner/releases), unzip it, and move `ci-runner.app` to your Applications folder. The app is signed with a Developer ID and notarized by Apple.
2. Open it. A cat appears in the menu bar.
3. The app downloads the base image, Cirrus Labs' macOS 27 with Xcode 27.2, and builds the runner image from it. The menu shows the progress. The download can take a few hours, and resumes where it stopped if it's interrupted. The app won't start if less than 120 GB of disk space is free.

Nothing else needs installing. The app starts and deletes VMs itself with `civm`, a small tool inside it built on Apple's Virtualization framework.

To build from source instead, you need Xcode with Swift 6:

```sh
git clone https://github.com/raumlabs/ci-runner.git
cd ci-runner/app
./build.sh
```

`build.sh` runs the tests, builds the app, installs it in `~/Applications` and opens it. If the app is already running, it quits it first, which deletes any VMs left.

## Connect to GitHub

1. Choose **Connect GitHub Account…** in the menu and enter an organization or user name. The app asks GitHub which kind of account it is.
2. The app opens GitHub's page for a new fine-grained token and tells you what to pick:

   | Setting | Organization | Personal account |
   | --- | --- | --- |
   | Resource owner | The organization | Your account |
   | Repository access | All repositories | All repositories |
   | Repository permissions | Actions: Read and write | Actions: Read and write<br>Administration: Read and write |
   | Organization permissions | Self-hosted runners: Read and write | |

   A personal account needs Administration because each runner is registered on the repository whose job it takes. Write access to Actions is used only by **Try again** in the menu. The token can't read or push code.
3. Copy the token and choose **Paste GitHub Token** in the menu. The app checks with GitHub that the token can manage runners for that account, saves it in your keychain, and clears the clipboard.
4. For an organization, open the organization's Settings › Actions › Runner groups › Default. Check that repository access covers the repositories you want, and that public repositories are not allowed.

When the menu shows **Waiting for jobs · N repos**, the runner is ready.

## Use it in a workflow

Point a job's `runs-on` at the runner's label:

```yaml
jobs:
  build:
    runs-on: [self-hosted, ci-runner]
```

The label is `ci-runner` unless you change it in Settings › macOS › Workflow Label.

### What a job gets

Each job runs in a new VM with 8 cores and 16 GB of memory (adjustable) and the user `admin`. The VM has:

- macOS 27.2 and Xcode 27.2 at `/Applications/Xcode_27.2.app`
- The iOS 27.2 simulator and the Metal toolchain
- Homebrew, Node.js, GitHub CLI (`gh`), jq and Python 3.15
- git set to drop and retry a connection that stalls for 60 seconds

Install anything else, such as xcodegen, in the job. AppleScript jobs that script the Finder, like laying out a DMG window, work too.

### Linux jobs

Turn on Settings › Linux › Also Take Linux Jobs. The app downloads Cirrus Labs' Ubuntu 24.04 image for arm64 (about 5 GB) and builds a Linux runner image from it. Linux jobs then ask for their own label, `ci-runner-linux` unless you change it:

```yaml
jobs:
  test:
    runs-on: [self-hosted, ci-runner-linux]
```

Each Linux job runs in a new VM with 4 cores and 8 GB of memory (adjustable) plus 4 GB of swap as on GitHub's runners, the user `admin` with passwordless `sudo`, and a 64 GB disk. The VM has Ubuntu 24.04, Node.js (the LTS release current when the image was built, with `npm install -g` allowed), GitHub CLI (`gh`), Rust (`rustup`), git, curl, jq, zip, Python 3 and the build tools (`build-essential`). `/home/runner`, the home of GitHub's runner user that some workflows write to by name, exists and is writable. Actions such as `actions/setup-node` and `pnpm/action-setup` install their tools for arm64 as they run. Docker isn't installed, so `services:` and container jobs stay on GitHub's runners.

The VMs are arm64, while GitHub's `ubuntu-latest` is x64. Most Node, Python and Go jobs run unchanged; a job that downloads x64-only binaries doesn't. Linux slots are separate from the macOS slots, and Linux VMs have no limit of two at a time.

### Secrets

Repository, environment and organization secrets work as they do on GitHub-hosted runners. GitHub sends them to the job inside the VM, so there is nothing to set up on the Mac. The VM can't reach the Mac's keychain, so a job that signs code imports its certificate from a secret, for example into a temporary keychain, the same as on a GitHub-hosted runner.

### Good to know

- Public repositories are skipped. Anyone can open a pull request there, and its code would run on your Mac.
- If no Mac is running the app, jobs wait. GitHub fails a job that waits for 24 hours. To move a job back to GitHub's machines, change `runs-on` to a GitHub label such as `macos-15`.

## How it works

The app runs one loop per slot (`runner-loop.sh`) and restarts it if it stops. Each slot does this:

1. Checks that the Mac has room for a VM. If it doesn't, it rests and looks again in 20 seconds.
2. Asks GitHub every 20 seconds whether a job is waiting for its label.
3. Gets a one-time runner registration (a JIT config) from GitHub for that job.
4. Clones a VM from the runner image and starts it. This takes about 15 seconds.
5. Runs the GitHub Actions runner in the VM, which takes the one job and exits.
6. Deletes the VM and goes back to step 1.

A VM is started only when a job is waiting, instead of keeping one running, because a running macOS VM holds all of its memory on the Mac whether it's busy or not. GitHub can't notify a Mac behind a home or office network, so the app asks instead: two requests per repository every 20 seconds, which for five repositories is about 20% of GitHub's hourly API limit. With more repositories, or more slots (each slot asks on its own, macOS and Linux slots alike), the app spaces out its checks to stay under half the limit together.

If a VM gets no job within 10 minutes (the job was cancelled, for example), it's deleted. If the runner fails within a minute, the slot waits 5 minutes before the next VM, so a broken image doesn't start VMs in a loop.

## Sharing jobs between Macs

Run the app on several Macs with the same account and label, and they share the jobs.

- When a job is waiting, every Mac with a free slot starts a VM for it. GitHub gives the job to the runner that asks first.
- The other Macs see that someone else took the job and back off at once. Before the VM starts, they hand back the registration. After that, they delete the VM within about 30 seconds.
- With several jobs waiting, each free Mac takes one.

Before starting a VM, a slot checks that the Mac has room. If it doesn't, the slot rests, another Mac takes the job, and the menu shows **Not taking jobs** with the reason. Settings › CI Runner › Take Jobs:

| Setting | Default | The slot rests when |
| --- | --- | --- |
| Only when this Mac has free memory and CPU | On | Free memory is less than the VM size plus 2 GB, or the 1-minute load average is 70% of the cores or more |
| Only when plugged in | Off | The Mac is on battery |
| Only when this Mac has been idle for 5 minutes | Off | The keyboard or mouse was used in the last 5 minutes |

## The app

- **Menu:** the runner's state (waiting, the running job and its time, problems), the last failed job with **Try again**, the three most recent jobs, and This Mac (CPU, memory, disk, VMs, network, power). Choosing a job opens its run on GitHub.
- **Try again:** reruns the failed job on GitHub. This needs Actions write access on the token. With a read-only token, the app says so and opens the run on GitHub.
- **Settings › General:** language (system, 한국어, English, 日本語), Open at Login, notifications, updates.
- **Settings › CI Runner:** turn the runner on or off, Take Jobs, Prevent Sleep While Plugged In, GitHub account and token.
- **Settings › macOS** and **Settings › Linux:** jobs at once (macOS 1 or 2, since macOS allows two macOS VMs at a time; Linux up to 4), VM size, workflow label, and rebuilding the runner image. Linux jobs are turned on here too. Changes apply after the running job ends.
- **Settings › Items:** which sections the menu shows.
- **Status from other tools:** write a JSON file to `~/Library/Application Support/ci-runner/Status/<name>.json` and the menu shows it as a section. The format is `ProviderStatus` in `app/Sources/RunnerCore/Records.swift`.

While the runner is on and the Mac is plugged in, the Mac doesn't sleep (`caffeinate -s`; turn it off with Prevent Sleep While Plugged In). On battery or with the lid closed it sleeps as usual, and jobs wait.

## Updates

About a minute after launch and every 6 hours after that, the app checks this repository's [releases](https://github.com/raumlabs/ci-runner/releases) for a newer version. You can also check from Settings › General › Updates › Check Now.

A new version is installed only after all of these pass:

- The zip matches the SHA-256 that GitHub reports for the release file.
- The app inside has the right bundle identifier and version.
- It is signed with the expected Developer ID, including the `civm` tool inside it.
- Gatekeeper accepts it as a notarized app.

The app installs the update when no job is running and no image is being built, then reopens. If the install fails, the previous version is put back. Turn off **Install new versions automatically** to get a menu item for each update instead. The update log is `~/Library/Logs/ci-runner/update.log`.

## Security

- The token stays in your Mac's keychain. Don't put it in files, commits or chat. The scripts pass it to `curl` on standard input, so it never appears in the process list.
- A VM never gets the token. It gets a runner registration that works for one job only.
- Jobs get their own `GITHUB_TOKEN` from GitHub, as on any runner.
- If you lose the Mac or think the token leaked, revoke the token on GitHub at once (for an organization: Settings › Personal access tokens › Active tokens). With the token, someone could register a runner of their own and receive your jobs, along with the secrets those jobs use.
- Don't open the runner to public repositories.

## Configuration

The app sets most values from its settings. `settings.sh` holds the defaults and the values the app doesn't show:

| Variable | Default | What it does |
| --- | --- | --- |
| `OWNER` | | The organization or user whose repositories' jobs this Mac runs |
| `OWNER_KIND` | `org` | `org`, or `user` for a personal account |
| `GUEST` | `macos` | What a slot's jobs run on: `macos`, or `linux` for arm64 Ubuntu |
| `LABEL` | `ci-runner`, `ci-runner-linux` | The label workflows ask for (macOS, Linux) |
| `CPU`, `MEMORY_MB` | `8`, `16384` (Linux: `4`, `8192`) | Each VM's cores and memory |
| `SLOTS` | `1` | Jobs at once: macOS 1 or 2, Linux up to 4 |
| `KEEP_AWAKE` | `1` | Keep the Mac awake while plugged in |
| `RESOURCE_CHECK`, `ONLY_ON_POWER`, `ONLY_WHEN_IDLE` | `1`, `0`, `0` | When a slot takes jobs (see [Sharing jobs between Macs](#sharing-jobs-between-macs)) |
| `REPOS` | | Watch only these repositories. Empty means every private repository with a workflow |
| `ALLOW_PUBLIC` | `0` | Set to `1` to include public repositories. Not recommended |
| `POLL_SECONDS` | `20` | How often to ask GitHub for waiting jobs |
| `MACOS_BASE_IMAGE`, `LINUX_BASE_IMAGE` | `ghcr.io/cirruslabs/macos-golden-gate-xcode:27.2`, `ghcr.io/cirruslabs/ubuntu:24.04` | The images the runner images are built from |
| `DISK_GB` | `64` | The Linux image's disk |
| `RUNNER_VERSION`, `MACOS_RUNNER_SHA256`, `LINUX_RUNNER_SHA256` | | The GitHub Actions runner put in the images |

To change a value that isn't in the app, edit `settings.sh`, reinstall with `app/build.sh`, and rebuild the image from Settings › macOS or Settings › Linux if you changed the image or the runner version.

### Without the app

The scripts also run on their own. Set `OWNER` (and `OWNER_KIND` and `LABEL`) in `settings.sh`, build the image with `./prepare-image.sh`, store the token in the keychain under the service `ci-runner` and the account `github`, and start the LaunchAgent with `./install.sh`. `./uninstall.sh` removes it. If you open the app later, it takes over from the LaunchAgent and removes it.

### Moving to another Mac

Choose **Quit ci-runner** on the old Mac (it deletes any VMs left), delete the app, and remove the token from Keychain Access (the `ci-runner` item). Then install on the new Mac as above.

## Troubleshooting

| What | Where |
| --- | --- |
| A slot's log | `~/Library/Logs/ci-runner/slot-1.log` |
| One VM's log | `~/Library/Logs/ci-runner/ci-<mac>-<slot>-<time>.log`, kept for 14 days |
| Images and VMs | `~/Library/Application Support/ci-runner/Images` and `…/VMs` |

The menu shows the reason when the runner can't work, such as no token, GitHub out of reach, or a VM that wouldn't start. More in [docs/troubleshooting.md](docs/troubleshooting.md).

## Development

```
app/
  Sources/RunnerCore/   what the menu shows and its text in each language (no AppKit, unit tested)
  Sources/CIRunner/     the AppKit menu bar app, settings and updater
  Sources/VMKit/, civm/ pulling, cloning and running VMs with Apple's Virtualization framework
  Icon/                 the icon source; make-icns.sh builds AppIcon.icns
runner-loop.sh          one slot: wait for a job, run it in a new VM, delete the VM
prepare-image.sh        builds the runner image from the base image
settings.sh             settings shared by the scripts
install.sh, uninstall.sh  the LaunchAgent for running without the app
tests/run.sh            script tests
```

### Tests

| What | How | When |
| --- | --- | --- |
| Script tests | `tests/run.sh` | After changing a script. They also run on every push and pull request on a GitHub Linux runner (`.github/workflows/test.yml`) |
| App tests | `cd app && swift test` | After changing the app. `./build.sh` runs them first |
| Runner check | `.github/workflows/runner-check.yml`, run from a private repository | After rebuilding the image or changing the scripts |

`tests/run.sh` starts no VM and calls no GitHub API. It replaces `civm`, the GitHub API, the keychain (`security`), `curl` and `launchctl` with stand-ins and checks what the scripts did with them. It runs on macOS's bash 3.2 and on Linux bash, and also runs `bash -n` and shellcheck. Pass part of a test name to run only matching tests, for example `tests/run.sh job_waiting`.

The runner check runs one real job on the runner and checks the VM: macOS 27 and Xcode 27.2, the tools listed above, nothing from the host Mac or an earlier job, and access to GitHub. The runner takes no jobs from public repositories, this one included, so copy the workflow into a private repository of the account the runner serves, set its label, and run it there with `gh workflow run runner-check.yml -R <owner>/<repo>`.

### Releasing

1. Raise the version in `app/VERSION`.
2. Build a signed, notarized release:

   ```sh
   cd app
   SIGN_IDENTITY="Developer ID Application: <Team Name> (<Team ID>)" ./build.sh --release
   ```

   This runs the tests, builds, signs with the Developer ID, notarizes and staples, and writes `app/build/ci-runner-<version>.zip`. Notarization uses the notarytool keychain profile `ci-runner-notary`. Create it once with `xcrun notarytool store-credentials ci-runner-notary --key <p8 file> --key-id <key ID> --issuer <issuer ID>`.
3. Commit, then `git tag v<version> && git push origin main v<version>`.
4. Publish the zip as a release:

   ```sh
   gh release create v<version> app/build/ci-runner-<version>.zip \
     --title "ci-runner <version>" --notes-file <notes>
   ```

   Installed apps pick up the release within 6 hours. The file must be named `ci-runner-<version>.zip`. The app ignores drafts and prereleases.

The updater accepts only builds signed by the team in `Updater.team` with the bundle identifier `Updater.bundleID`, from the feed in `Updater.latest` (`app/Sources/CIRunner/Updater.swift`). A build signed by anyone else won't update itself from the official releases. To ship your own builds, change those three values.

## Documentation

These documents are in Korean.

- [docs/how-it-works.md](docs/how-it-works.md): when a VM starts, why the app polls GitHub, API limits, the image, the token, sleep and updates
- [docs/decisions.md](docs/decisions.md): the options compared, VM speed measurements, and other decisions
- [docs/troubleshooting.md](docs/troubleshooting.md): where to look, and problems met and how they were fixed
- [docs/raumlabs.md](docs/raumlabs.md): how Raum Labs runs it (label, repositories, token, release signing)

## License

ci-runner is released under the [MIT License](LICENSE).
