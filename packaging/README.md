# Debian packages

Three packages for Debian and Raspberry Pi OS 13 (trixie) and 12 (bookworm),
on amd64, arm64 and armhf, and for Fedora 45 and 44 (x86_64, aarch64).

**Supported releases:** the newest two Debian / Raspberry Pi OS suites and
Fedora's supported releases (`DEBIAN_SUITES`, `RASPIOS_SUITES` and
`FEDORA_RELEASES` in [pins.env](pins.env), newest first). Every package is
built per release: Debian versions get the suite's suffix (`0.1.0-1~deb13`,
`~deb12`; [suites.sh](suites.sh)) so one repository pool holds all suites and
a system upgraded to the next suite upgrades the packages; RPMs carry
Fedora's `.fcNN`. When a new release comes out, add it first in the list (a
Debian suite also gets its suffix in `suites.sh`), drop the oldest, and
update the CI matrices in [packages.yml](../.github/workflows/packages.yml).

There is one armhf build per suite for all 32-bit ARM systems. There is one armhf build for all 32-bit ARM systems: it is made on
Raspberry Pi OS's own base ([raspios/](raspios/): debootstrap from its
archives, keys checked against the fingerprints in `pins.env`), so it is
ARMv6+VFP code that runs on Pi Zero / Pi 1, on newer Pis and on Debian armhf.
It is tested on Raspberry Pi OS with QEMU emulating an ARM1176 CPU (where any
ARMv7 code would fail) and on Debian armhf of the same suite:

| Package | Contents |
|---|---|
| `flightsurf-feeder` (all) | `flightsurf-feeder` command, setup, wrappers, `flightsurf-feed` and `flightsurf-mlat` services, `/etc/flightsurf/feeder.conf` (conffile) |
| `flightsurf-readsb` | the feed client: the FlightSurf readsb fork, network only, in `/usr/lib/flightsurf-readsb/` |
| `flightsurf-mlat-client` | the FlightSurf mlat-client fork, in `/usr/lib/flightsurf-mlat-client/` |

The forks are built from the commits pinned in [pins.env](pins.env), with
their licences, a `SOURCE` note (repository and commit) in
`/usr/share/doc/<package>/`, and the source archive of each commit next to the
packages (`dist/<suite>/<arch>/source/`). Nothing is compiled on the receiver and
nothing goes to `/usr/local`.

| Path | Use |
|---|---|
| `/usr/sbin/flightsurf-feeder` | `setup`, `accept-terms`, `status`, `show-uuid`, `create-uuid`, `migrate` |
| `/etc/flightsurf/feeder.conf` | settings (conffile) |
| `/var/lib/flightsurf/` | UUID, MLAT state, setup marker |
| `/usr/lib/flightsurf-feeder/` | scripts (same as the script install) |

Fedora (x86_64, aarch64; `FEDORA_RELEASES` in `pins.env`) gets the
same three packages as RPMs ([rpm/](rpm/)), with the same paths. RPM has no
purge: `dnf remove` stops the services and keeps `/etc/flightsurf` and
`/var/lib/flightsurf` (the settings file is not owned by the package, so it
is never renamed to `.rpmsave`); delete them by hand to clean up. The MLAT
client needs `python3-pyasyncore` there and on Debian trixie (asyncore left
Python in 3.12).

## Lifecycle

- **Install** sends nothing: the services are installed but neither enabled
  nor started, and no UUID is created. `sudo flightsurf-feeder setup` asks for
  the terms and settings, creates the UUID and enables the services.
- **Upgrade** keeps the settings and UUID, restarts running services and
  leaves stopped, disabled and masked ones as they are.
- **Remove** stops both services (MLAT too) and keeps settings and UUID.
  **Purge** deletes them; the UUID is first copied to
  `/var/backups/flightsurf-uuid.<date>`.
- **Migration** from the script install runs on the first install
  (`packaging/feeder/migrate.sh`): the UUID is copied to `/var/lib/flightsurf`,
  `/etc/default/flightsurf` to `/etc/flightsurf/feeder.conf`, and the service
  state is kept (same unit names). Original entry scripts are preserved beside
  their paths with a `.pre-package` suffix. The legacy `update.sh`, `setup.sh`,
  `install.sh` and `uninstall.sh` are replaced with guards that refuse to run
  while the package is installed, and run the preserved scripts after removal.
  A failed migration can be retried with `sudo flightsurf-feeder migrate`.

## Build and test locally

Needs Docker with buildx (QEMU runs the foreign architectures). Every test
container is removed when a run ends, also on failure
([tests/docker-cleanup.sh](../tests/docker-cleanup.sh)). The scripts build
and test one release: `FS_SUITE` (Debian, default the first of
`DEBIAN_SUITES`) or `FS_FEDORA_RELEASE` (default the first of
`FEDORA_RELEASES`):

```
bash packaging/build.sh              # trixie: amd64 arm64 armhf -> dist/trixie/<arch>/
FS_SUITE=bookworm bash packaging/build.sh arm64   # one suite and architecture
bash packaging/build.sh armhf        # on Raspberry Pi OS (builds its base image first)
bash tests/packages/run.sh arm64     # lifecycle tests in a systemd container
bash tests/packages/run.sh armhf     # armhf on Raspberry Pi OS (emulated ARM1176)
bash tests/packages/run.sh armhf-debian  # the same armhf packages on Debian armhf
FS_SUITE=bookworm bash tests/packages/repo.sh arm64   # signed APT repository (throwaway key)
bash packaging/rpm/build.sh aarch64  # Fedora 45 RPMs -> dist/rpm/45/<arch>/
FS_FEDORA_RELEASE=44 bash packaging/rpm/build.sh aarch64 && FS_FEDORA_RELEASE=44 bash tests/packages/rpm.sh aarch64
```

The tests install the packages, run setup with the real readsb against a local
Beast source and a local stand-in server (no network), then upgrade, remove,
reinstall, purge and migrate a script install. The GitHub workflow
[packages.yml](../.github/workflows/packages.yml) runs the same commands.

To change a fork's version, update its commit and version in `pins.env`.
