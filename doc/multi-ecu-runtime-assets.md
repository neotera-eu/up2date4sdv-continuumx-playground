# Multi-ECU runtime assets — Git submodule

The public Playground uses [up2date4sdv-continuumx-mapper-binaries](https://github.com/neotera-eu/up2date4sdv-continuumx-mapper-binaries), a binary-only Git repository mounted at `bin/`. The parent repository pins the exact runtime commit; a human-readable tag such as `v1.1.0` is convenient for selecting that commit. No private source, SDK, Go toolchain, download manager, or Git LFS is needed by Playground users.

## Layout

```text
continuumx-playground/
├── .gitmodules                         # created by git submodule add
├── bin/                                # one Git submodule
│   ├── mapper/
│   │   ├── linux-amd64/virtual-ethernet-mapper
│   │   └── linux-arm64/virtual-ethernet-mapper
│   └── ecu/
│       ├── linux-amd64/                  # four firmware candidates
│       └── linux-arm64/                  # same four candidate names
├── config/                             # shared mapper configuration
├── deploy/                             # shared native service units/helpers
├── manifests/samples/devices/
│   ├── thermal-device-model.yaml
│   ├── tire-pressure-device-model.yaml
│   ├── thermal-device-instance.yaml      # AMD64
│   ├── tire-pressure-device-instance.yaml
│   └── linux-arm64/                     # both ARM64 instances and identical model copies
├── SHA256SUMS                          # original AMD64 release inventory
├── RELEASE-METADATA.txt                 # original AMD64 release provenance
├── SHA256SUMS.arm64                    # original ARM64 release inventory
└── RELEASE-METADATA.arm64.txt           # original ARM64 release provenance
```

The binary repository root contains `mapper/` and `ecu/`, **not another `bin/`**. There are ten executable files: one mapper and two firmware candidates for each of the two ECU types, per architecture. The original AMD64 paths remain intact for Docker's mapper and firmware-catalog build inputs. Configuration, activation helpers, manifests and metadata stay in the Playground parent repository. Runtime versions (`v1.1.0`) are independent of simulated firmware identities (`sim-1.0.0`, `sim-1.1.0`).

## Obtain and verify

```bash
git clone --recurse-submodules https://github.com/neotera-eu/continuumx-playground.git
cd continuumx-playground
# For later updates to an existing checkout, pull the parent first:
git submodule sync --recursive
git submodule update --init --recursive
git submodule status bin
./scripts/prepare-playground-release.sh --verify --arch amd64
./scripts/prepare-playground-release.sh --verify --arch arm64
```

On an AMD64 workstation the ARM64 verifier requires QEMU user-mode (`qemu-user-static-aarch64` on Fedora; `qemu-user-static` on Debian/Ubuntu). On an ARM64 host, the ARM64 verifier runs natively. The existing default `--verify` means AMD64. The verifier maps the ARM64 release's original manifest and metadata paths into the parent tree, keeping both original inventories and hashes unchanged. It checks all 16 artifacts for each architecture, not merely the binaries. AMD64 can additionally be verified with `sha256sum -c SHA256SUMS`. Do not run that command directly against the ARM64 inventory from the parent root because its manifest and metadata paths are deliberately relocated.

Do not use `git submodule update --remote` for normal deployment. The parent records a gitlink (mode `160000`) pointing to a specific binary repository commit. A tag is for humans; the gitlink is the actual lock. A detached HEAD in `bin/` is normal. If you have local changes in the submodule, preserve them before changing the pin. A source ZIP does not contain submodule files. A shallow clone (`git clone --depth 1 --recurse-submodules --shallow-submodules ...`) reduces history transfer when the server supports fetching the pinned commit. A recursive clone still downloads the current binary set, including both architectures; submodules isolate bulk rather than compress it away.

## Maintainer hand-off

Use the approved, locally generated AMD64 and ARM64 archives for the same runtime version and build provenance. Verify both original inventories from their extracted release roots before copying. The common config, the three native systemd units, two activation helpers and two DeviceModels must agree between archives. Keep the two architecture-specific instances separate; the two ARM64 model files must match the shared AMD64 models byte-for-byte. Copy only `bin/mapper/` and `bin/ecu/` into the binary repository, preserving executable bits. Copy the original release metadata/checksums and all four ARM64 manifest YAMLs into the parent paths above. Do not copy developer stages, source trees, SDKs or private Git history. Check license and redistribution obligations. See the [submodule maintenance procedure](runtime-submodule-maintenance.md) for precise commands, including first migration and later updates.

The previous `v1.0.0` runtime metadata is superseded by the original approved `v1.1.0` metadata during migration, not by regenerating checksums. Keep the previous runtime archived privately for rollback. Docker paths remain compatible, but a new binary version is a changed build input: coordinate a clean Docker build and functional regression with its maintainer. Do not edit `docker/` or its guides as part of this migration.
