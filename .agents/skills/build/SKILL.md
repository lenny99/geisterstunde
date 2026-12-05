---
name: build
description: >-
  The Containerfile, Justfile, build phases, image pinning, and the example
  scripts. Use when changing how the image is assembled or activating an
  example.
---

# Build

## The Containerfile

It is the source of truth for image assembly, and it is written to be read. Its
structure, in order:

1. **Identity** — `ARG IMAGE_NAME`, `IMAGE_VENDOR`, `UBLUE_IMAGE_TAG`, and the
   `# Name:` comment. The name actually published is the repository name; these
   are the local fallback and the image metadata.
2. **Context stage** — `COPY build /build`, `COPY custom /custom`, then the two
   OCI images into `/oci/common` and `/oci/brew`.
3. **Base** — the `FROM` line. The only place the base is chosen; the Fedora
   major, the image name, and the digest all follow from it.
4. **Phases** — one `RUN` block per script, in the order they are named.
   [build/README.md](../../../build/README.md) lists them.
5. **Metadata** — the `LABEL` block, fed by ARGs declared late so a new version
   or commit only invalidates the label layer.

Order matters for cache: volatile values go after the expensive layers.

## The Justfile

```bash
just build            # build the image
just build-qcow2      # build a QCOW2 disk image
just build-iso        # build an installer ISO
just run-vm-qcow2     # boot the image in a VM
just test-unit        # run the suite
just lint             # shellcheck every tracked script
just check            # verify Justfile syntax
```

`just --list` has the rest. `IMAGE_NAME` defaults to the value in the Justfile
and is overridable by the `IMAGE_NAME` environment variable; CI sets that from
the repository name.

`build-iso` gives installed machines a `bootc` origin built from the image's
`image-info.json` `image-ref` plus the tag you pass, e.g. `just build-iso
ghcr.io/projectbluefin/finpilot stable`. Never read the channel from the baked
`image-tag`: CI builds only as `stable-testing` and `:stable` is a digest copy,
so that value is `stable-testing` even in the stable image.

`iso/disk.toml` defines the local `testy` account (password `testy`, `wheel`)
for QCOW2/raw VM builds. It is not in the container image and not in the ISO
path; the installer creates the real account through Anaconda.

## Pinning

Every OCI reference is pinned by digest and updated by Renovate: the base image,
`projectbluefin/common`, `ublue-os/brew`, `bootc-image-builder`, and the GitHub
Actions. Do not hand-edit a digest; let Renovate propose it.

Exception: the base image's Fedora major (the final `FROM
quay.io/fedora-ostree-desktops/silverblue:N` in `Containerfile`) is *not*
updated by Renovate. The `packageRules` entry in `.github/renovate.json` that
matches `matchDepNames: ["quay.io/fedora-ostree-desktops/*"]` with
`matchUpdateTypes: ["major"]` sets `enabled: false`, so *no* major update is
proposed for that namespace — including an already-released one such as
44 -> 45. That is deliberate: the namespace also tags unreleased branches, and
every major rebase is a manual step tied to a known-good validation. Bump the
tag in `Containerfile` by hand when the next major is released and validated.

The base image's `FROM` line is the only place the base is chosen, so the Fedora
major cannot desync the way a hand-maintained `FEDORA_MAJOR_VERSION` ARG could.
Two readers derive it from that base: `just build` parses the tag for the version
string, and `00-image-info.sh` reads the base's `os-release` for the image
metadata.

`BASE_IMAGE_NAME` has no default in the Containerfile on purpose: a stale default
like `silverblue` would silently mislabel a CentOS or Hummingbird fork. `just
build` fills it from the `FROM` line and `00-image-info.sh` hard-fails on an empty
value, so build through `just`; a bare `podman build .` is unsupported.

## Pinned tools

`25-babashka.sh` installs the official static Babashka release at `/usr/bin/bb`.
Its version is tracked by Renovate through a `# renovate: datasource=github-releases`
comment in the script; do not hand-edit it. The tarball is verified against the
release's `.sha256`, which is fetched from the same release rather than pinned in
the repository. Use the static release, not the `ghcr.io/babashka/babashka`
image: that image's `bb` is dynamically linked against its own distribution's
glibc, while the static release runs both in the Fedora build and on the
installed image. Babashka is deliberately a plain phase, not an RPM or a
third-party repository.

## Babashka phases

`25-babashka.sh` installs `bb` before the later phases, so a new phase can be an
executable `.clj` script with a `#!/usr/bin/env bb` shebang; the Containerfile
runs it directly. Keep it dependency-free (built-in namespaces only) and give it
a `--dry-run` mode that prints commands and generated files without touching the
system. `60-noctalia-stack.clj` is the worked example, and the unit suite calls
its dry-run without root.

## Third-party repositories

Terra is a build-time source only. `60-noctalia-stack.clj` adds it for
Umbriel/Luciole/Greeter, then removes `terra-release` and the GPG key package
before cleanup, because `90-cleanup.sh` fails the build if any non-Fedora
repository is still enabled. Install Fedora packages *before* adding Terra so a
package that exists in both resolves to Fedora's version. Terra's Noctalia,
Umbriel and Luciole packages are nightlies: the image picks up whatever the
repository held at build time, and a rebuild is the update path. Noctalia
Greeter is a tagged Terra release.

Do not add `power-profiles-daemon` to the stack. The Silverblue base ships
`tuned-ppd`, which provides the same `ppd-service` D-Bus API and conflicts with
the `power-profiles-daemon` RPM. Noctalia's power-profile widget uses whichever
provider is running; the base's one is correct.

Fedora Atomic resolves system groups from `/usr/lib/group` through nss-altfiles.
`usermod -aG` silently does nothing for a group that is not in `/etc/group`, so
`60-noctalia-stack.clj` writes a local `/etc/group` override with the system GID
and existing members before adding `greetd` to `video`, `input` and `render`.
Do not replace that with a bare `usermod`; the greeter needs real DRM/input
access.

## Examples

`build/*.sh.example` are inactive until you activate them: rename the file off
`.example` and add a `RUN` block after the package phase.
[build/README.md](../../../build/README.md) has the block to copy.

`50-nvidia.sh.example` pulls `ghcr.io/ublue-os/akmods-nvidia-open` through a
`skopeo` policy that accepts only images signed by `build/akmods-cosign.pub`, a
copy of [ublue-os/akmods `cosign.pub`](https://github.com/ublue-os/akmods/blob/main/cosign.pub).
If upstream rotates that key, update the copy; do not weaken the policy to
`insecureAcceptAnything` to get a build through.
