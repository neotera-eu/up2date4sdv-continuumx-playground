# Maintain the public binary submodule

This replaces the release-download-manager proposal. It uses standard Git only for distribution. The binary repository is public, separate from the private Mappers development repository, and mounted as `bin/` in Playground. The parent commit pins an exact binary commit. No GitHub Release assets, runtime lock JSON, download/cache manager, or Docker hydration step is required.

## A. Prepare the approved artifacts (one time for v1.1.0)

Use your two original, locally generated and regression-tested Mappers archives. Do not rebuild on behalf of public users. The following assumes they are in a directory you choose; set the actual path. Run blocks in the same Bash session, stopping on failure. Preserve the originals and prior AMD64 baseline for rollback. Review licensing/redistribution requirements before making binaries public.

```bash
read -r -p 'Absolute directory containing both approved archives: ' ASSETS
VERSION=v1.1.0
WORK=$(mktemp -d)
for arch in amd64 arm64; do
  name="continuumx-playground-release-$VERSION-linux-$arch"
  tar -xzf "$ASSETS/$name.tar.gz" -C "$WORK" || exit 1
  (
    set -e
    cd "$WORK/$name"
    sha256sum -c --strict SHA256SUMS
    grep -Fx "release=$VERSION" RELEASE-METADATA.txt
    grep -Fx "binary_target=linux/$arch" RELEASE-METADATA.txt
    test "$(find . -type f | wc -l)" -eq 17
    test "$(wc -l < SHA256SUMS)" -eq 16
  ) || exit 1
done
AMD="$WORK/continuumx-playground-release-$VERSION-linux-amd64"
ARM="$WORK/continuumx-playground-release-$VERSION-linux-arm64"
```

Compare source/SDK commit metadata and all common assets. For this reference deployment both native packages must come from the same source and SDK revisions. The only differing YAMLs should be the Device instances.

```bash
for key in source_git_commit sdk_api_git_commit sdk_mapper_framework_git_commit; do
  test "$(grep -E "^$key=" "$AMD/RELEASE-METADATA.txt")" = \
       "$(grep -E "^$key=" "$ARM/RELEASE-METADATA.txt")" || exit 1
done
for dir in config deploy; do diff -r "$AMD/$dir" "$ARM/$dir" || exit 1; done
for ecu in thermal tire-pressure; do
  f="manifests/samples/devices/$ecu-device-model.yaml"
  cmp "$AMD/$f" "$ARM/$f" || exit 1
  for arch in amd64 arm64; do
    case "$arch" in amd64) r=$AMD; node=u2deb-edge; suffix=001 ;; arm64) r=$ARM; node=u2deb-edge-mp25-0; suffix=arm64-001 ;; esac
    f="$r/manifests/samples/devices/$ecu-device-instance.yaml"
    grep -Fx "  nodeName: $node" "$f" || exit 1
    grep -Fx "  name: automotive-$ecu-ecu-fw-$suffix" "$f" || exit 1
    grep -Fx "      endpoint: virtual-ethernet://automotive-$ecu-ecu-fw-$suffix" "$f" || exit 1
  done
done
```

## B. Create and populate the public binary repository

Skip this section if the approved binaries are already published and tagged.

Create a new **empty public** Git repository in GitHub (repository `up2date4sdv-continuumx-mapper-binaries` for this Playground; reuse it if already created). Do not initialize with a README. Use an absolute public HTTPS clone URL so a Playground mirror can fetch it without credentials. If license notices are required, include them or publish them as required by the license; do not omit legal notices merely to keep the repository binary-only.

```bash
read -r -p 'New public binary repo HTTPS URL: ' BIN_URL
BIN_REPO=$(mktemp -d "$HOME/cx-mapper-binaries.XXXXXXXX")
git -C "$BIN_REPO" init -b main
mkdir -p "$BIN_REPO/mapper" "$BIN_REPO/ecu"
for arch in amd64 arm64; do
  case "$arch" in amd64) r=$AMD ;; arm64) r=$ARM ;; esac
  cp -a "$r/bin/mapper/linux-$arch" "$BIN_REPO/mapper/"
  cp -a "$r/bin/ecu/linux-$arch" "$BIN_REPO/ecu/"
done
find "$BIN_REPO/mapper" "$BIN_REPO/ecu" -type f -print
# Expect ten executable files, no private source or SDK.
test "$(find "$BIN_REPO/mapper" "$BIN_REPO/ecu" -type f | wc -l)" -eq 10 || exit 1
find "$BIN_REPO/mapper" "$BIN_REPO/ecu" -type f ! -executable -print
# The preceding find must print nothing.
git -C "$BIN_REPO" add mapper ecu
git -C "$BIN_REPO" diff --cached --stat
git -C "$BIN_REPO" ls-files -s
```

Review the index (all binaries `100755`, no private content), then publish the versioned commit. Do not move an existing published tag to different bytes.

```bash
git -C "$BIN_REPO" commit -m "runtime: publish Linux amd64 and arm64 v1.1.0"
git -C "$BIN_REPO" tag -a "$VERSION" -m "ContinuumX mapper and ECU runtime $VERSION"
git -C "$BIN_REPO" remote add origin "$BIN_URL"
git -C "$BIN_REPO" push -u origin main
git -C "$BIN_REPO" push origin "$VERSION"
PIN=$(git -C "$BIN_REPO" rev-parse "$VERSION^{commit}")
printf 'Runtime pin: %s\n' "$PIN"
```

## C. Migrate the Playground on its feature branch

If `git ls-files -s bin` already shows one mode `160000` entry, do not repeat the migration. Confirm the selected commit and public HTTPS URL instead.

Use the attached last-good source as the baseline, not the earlier download-manager integration. Check your actual branch and working tree. Apply the integration patch from the companion package (instructions in its review file). Do not merge until the real submodule and release metadata are present. Before replacing old `bin/`, check its tracked inventory and original AMD64 checksum baseline; keep a copy outside the checkout. If there are extra files, stop and review them. No `git reset --hard` is needed.

```bash
cd /path/to/continuumx-playground
# On the new feature branch, after applying the supplied integration patch.
git ls-files bin
sha256sum -c SHA256SUMS
BACKUP=$(mktemp -d "$HOME/cx-old-playground-runtime.XXXXXXXX")
cp -a SHA256SUMS RELEASE-METADATA.txt "$BACKUP/"
# Remove old Git index entries, keeping working files until the backup move.
git rm -r --cached --ignore-unmatch -- bin
if [[ -d bin ]]; then mv bin "$BACKUP/bin"; fi
# Use the actual public URL and commit from B, not a guessed placeholder.
git submodule add --name runtime-binaries "$BIN_URL" bin
git -C bin fetch origin --tags
git -C bin checkout --detach "$PIN"
git add .gitmodules bin
git ls-files -s bin
git submodule status bin
```

`git ls-files -s bin` must show exactly one mode `160000` entry and the selected commit. The `.gitmodules` file must contain the actual public URL and path `bin`. Git stores the pinned commit in the parent index; a separate lock is unnecessary. The old files are preserved at `$BACKUP/bin`, and their historical Git commits remain unchanged.

## D. Import the original release metadata and ARM64 manifests

All shared native assets and AMD64 instances in the Playground must match the new release. The prior baseline matches the earlier supplied private Mappers source for most common files, but the actual v1.1.0 archive is authoritative. Compare first. If anything differs, stop and review the specific discrepancy with the Docker maintainer; do not blindly overwrite shared files or regenerate hashes. The following checks cover only the canonical files and ignore unrelated legacy Docker inputs.

```bash
for f in \
  config/virtual-ethernet-mapper.yaml \
  deploy/systemd/continuumx-virtual-ethernet-mapper.service \
  deploy/systemd/continuumx-virtual-thermal-ecu.service \
  deploy/systemd/continuumx-virtual-tire-ecu.service \
  deploy/libexec/activate-virtual-thermal-ecu \
  deploy/libexec/activate-virtual-tire-ecu \
  manifests/samples/devices/thermal-device-model.yaml \
  manifests/samples/devices/tire-pressure-device-model.yaml \
  manifests/samples/devices/thermal-device-instance.yaml \
  manifests/samples/devices/tire-pressure-device-instance.yaml; do
    cmp "$AMD/$f" "$f" || exit 1
done
# Verify the already-pinned submodule against both approved packages before import.
for arch in amd64 arm64; do
  case "$arch" in amd64) r=$AMD ;; arm64) r=$ARM ;; esac
  for part in mapper ecu; do
    diff -r "$r/bin/$part/linux-$arch" "bin/$part/linux-$arch" || exit 1
  done
done
mkdir -p manifests/samples/devices/linux-arm64
cp "$AMD/SHA256SUMS" "$AMD/RELEASE-METADATA.txt" .
cp "$ARM/SHA256SUMS" SHA256SUMS.arm64
cp "$ARM/RELEASE-METADATA.txt" RELEASE-METADATA.arm64.txt
for ecu in thermal tire-pressure; do
  for kind in model instance; do
    cp "$ARM/manifests/samples/devices/$ecu-device-$kind.yaml" \
      "manifests/samples/devices/linux-arm64/$ecu-device-$kind.yaml"
  done
done
git add SHA256SUMS RELEASE-METADATA.txt SHA256SUMS.arm64 RELEASE-METADATA.arm64.txt manifests/samples/devices/linux-arm64/
```

The original hashes and metadata are unmodified. The ARM64 checksum entries still use their original archive-relative names; the read-only verifier resolves them to the suffixed root metadata and ARM64 YAML directory, so no custom release manager is required. The v1.0.0 checksum file stays in the old Git history and backup, not in the new parent commit.

## E. Validate, commit and review

Install QEMU user-mode on the AMD64 workstation (`sudo dnf install qemu-user-static-aarch64` on Fedora), Python 3, gcc, file and coreutils. Fetch the tags if necessary. Run the following in a subshell so a failed gate stops the checks without closing your interactive terminal. Then review the output.

```bash
(
set -euo pipefail
git submodule sync --recursive
git -C bin fetch origin --tags
bash -n scripts/prepare-playground-release.sh
python3 -m unittest discover -s tests -v
sha256sum -c SHA256SUMS
./scripts/prepare-playground-release.sh --verify --arch amd64
./scripts/prepare-playground-release.sh --verify --arch arm64
git submodule status bin
git -C bin status --short
test -z "$(git -C bin status --porcelain)"
git ls-files -s bin
# Compare the actual checkout with the parent index and release tag.
test "$(git -C bin rev-parse HEAD)" = "$(git ls-files -s bin | awk '$1 == 160000 {print $2}')" || exit 1
test "$(git -C bin rev-parse 'v1.1.0^{commit}')" = "$(git -C bin rev-parse HEAD)" || exit 1
for key in release source_git_commit sdk_api_git_commit sdk_mapper_framework_git_commit; do
  test "$(grep -E "^$key=" RELEASE-METADATA.txt)" = "$(grep -E "^$key=" RELEASE-METADATA.arm64.txt)" || exit 1
done
git diff --cached --check
git diff --cached --stat
git diff --cached -- docker/ doc/docker-playground-howto.md doc/docker-playground-demo.md doc/docker-firmware-catalog-test.md
)
```

All verifications must pass, the submodule must be clean and the final protected-path diff must be empty. Confirm the parent index includes the documentation/CI patch, metadata, ARM64 instances, `.gitmodules` and the gitlink. Commit and push your feature branch; make sure CI and an unauthenticated recursive clone work before merging. Validate the Docker build from that clone with its maintainer because its AMD64 binary inputs have changed. The Docker paths are identical, but functional compatibility is not guaranteed by paths alone.

```bash
git commit -m "feat(playground): pin multi-architecture mapper runtime submodule"
git push -u origin feat/multiarch-binary-submodule
```

## F. Future runtime updates

Keep publishing approved binaries to the public binary repository, using new commits/tags. Copy both architecture-specific `mapper/` and `ecu/` directories from verified local packages, commit, tag and push. In the parent checkout fetch tags and select the new exact commit. For example, for a future `v1.1.1`:

```bash
git -C bin fetch origin --tags
git -C bin checkout --detach 'v1.1.1^{commit}'
git add bin
```

Repeat A/D/E with the new pair (adjust the tag in E), including original checksum/metadata and all four ARM64 manifest files. Review any changed common assets explicitly. Commit the gitlink and matching metadata together; publish the binary commit first so no parent references an unavailable commit. Do not force-push/delete older runtime commits referenced by previous Playground versions. A new clone without submodules is lightweight, but a recursive clone downloads both architectures' binary files; the separate binary repo itself accumulates history. Use shallow cloning if appropriate, without rewriting shared history. No releases, caches or external scripts are necessary for the distribution workflow.
