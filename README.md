# FlightSurf feeder

- Shares the ADS-B data your receiver decodes with [flightsurf.io](https://flightsurf.io/), and optionally takes part in MLAT
- Works next to your existing decoder (readsb, dump1090, ...) and other feed clients
- Setup asks you to accept the [feeder terms](TERMS.md): what is sent, shown and kept, and how to stop

# Install

Have an ADS-B decoder with Beast output running (port 30005), then:

```
curl -fsSL -o /tmp/flightsurf-feed.sh https://flightsurf.io/feed.sh
sudo bash /tmp/flightsurf-feed.sh
```

`feed.sh` picks the way to install:

- **Packages** on Debian and Raspberry Pi OS 13 (trixie) or 12 (bookworm) on `amd64`, `arm64` and
  `armhf`, and Fedora 45 or 44 on `x86_64` and `aarch64`: it checks the repository key against the
  fingerprint built into the script, installs `flightsurf-repository` and `flightsurf-feeder`, then runs
  `sudo flightsurf-feeder setup`. Run again later, it upgrades the packages and runs the setup.
- The **install script** on every other system ([below](#install-with-the-script)). An install made
  with the script moves to the packages when they are installed: UUID, settings and service state are
  kept.

Until the first signed release of the packages, `feed.sh` uses the install script everywhere. On
ADSB.im, wait: FlightSurf support for ADSB.im is in preparation. The steps below do the package install
by hand.

# Install with apt (Debian / Raspberry Pi OS trixie or bookworm)

For `amd64`, `arm64` and `armhf`: every Raspberry Pi from the Pi 1 and Zero on, with 32-bit or 64-bit
Raspberry Pi OS, and Debian 13 or 12 on PCs and ARM boards.

## 1. Prepare your receiver

Have an ADS-B decoder running that offers Beast output, on this machine (port 30005) or another one.
Find your antenna's exact position and altitude (for MLAT): <https://www.freemaptools.com/elevation-finder.htm>

## 2. Add the FlightSurf package repository

Download the signing key and check its fingerprint (`sudo apt install gnupg` if `gpg` is missing).
It must be `8BCE 22B0 0E4D 17D6 CC62  B87F 8857 670B B495 CFAA`, the same as published on flightsurf.io:

```
sudo curl -fsSLo /usr/share/keyrings/flightsurf-archive-keyring.gpg https://flightsurf.github.io/flightsurf-feeder/apt/flightsurf-archive-keyring.gpg
gpg --show-keys /usr/share/keyrings/flightsurf-archive-keyring.gpg
```

Only continue if the fingerprint matches. Then install the repository configuration; from then on it
keeps itself up to date (a new address or key arrives as an update):

```
echo "deb [signed-by=/usr/share/keyrings/flightsurf-archive-keyring.gpg] https://flightsurf.github.io/flightsurf-feeder/apt $(. /etc/os-release; echo "$VERSION_CODENAME") main" | sudo tee /etc/apt/sources.list.d/flightsurf-setup.list
sudo apt update
sudo apt install flightsurf-repository
sudo rm /etc/apt/sources.list.d/flightsurf-setup.list
```

## 3. Install

```
sudo apt update
sudo apt install flightsurf-feeder
```

This also installs `flightsurf-readsb` (the feed client) and `flightsurf-mlat-client` (MLAT). Installing
sends nothing: no service starts until you run the setup.

## 4. Set up and start

```
sudo flightsurf-feeder setup
```

Read and accept the terms, choose MLAT, and enter your location; setup saves only after you confirm,
then starts feeding and shows what it can see:

- **Service**: the feed client runs;
- **Receiver data**: messages arrive from your decoder;
- **Server**: the feed client is connected to FlightSurf;
- **Receipt**: unconfirmed; check your feeder page (step 6).

If no decoder answers, setup offers Retry, Edit source (host:port) or Save without starting. Run the
setup again at any time to change settings; it keeps everything it does not ask about.

## 5. Check

```
flightsurf-feeder status
sudo journalctl -u flightsurf-feed --no-pager -n 20
sudo journalctl -u flightsurf-mlat --no-pager -n 20
```

## 6. Claim your feeder

```
flightsurf-feeder show-uuid
```

Sign in at <https://flightsurf.io/feeders> and claim the feeder with its full UUID; your feeder page
then shows what FlightSurf received. Keep the UUID private: whoever claims it first owns it.

## 7. Update

```
sudo apt update
sudo apt upgrade
```

Updates keep your settings and UUID, restart running services and leave stopped or disabled ones as they
are. When the [terms](TERMS.md) change, your feeder keeps sending; accept the new version with
`sudo flightsurf-feeder accept-terms`.

## 8. Remove

```
sudo apt remove flightsurf-feeder        # stops sending; keeps settings and UUID
sudo apt purge flightsurf-feeder         # also deletes them (the UUID is saved in /var/backups)
sudo apt remove flightsurf-readsb flightsurf-mlat-client flightsurf-repository
```

Settings: `/etc/flightsurf/feeder.conf`. UUID: `/var/lib/flightsurf/flightsurf-uuid`. More about the
packages: [packaging/README.md](packaging/README.md); the repository and its key:
[packaging/REPOSITORY.md](packaging/REPOSITORY.md).

# Install with dnf (Fedora)

For `x86_64` and `aarch64`, on Fedora 45 or 44 (`FEDORA_RELEASES` in
[packaging/pins.env](packaging/pins.env)). Import the key after checking its fingerprint
(`8BCE 22B0 0E4D 17D6 CC62  B87F 8857 670B B495 CFAA`, as above), then install the repository configuration and the feeder:

```
curl -fsSLo /tmp/RPM-GPG-KEY-flightsurf https://flightsurf.github.io/flightsurf-feeder/rpm/RPM-GPG-KEY-flightsurf
gpg --show-keys /tmp/RPM-GPG-KEY-flightsurf
sudo rpm --import /tmp/RPM-GPG-KEY-flightsurf
sudo dnf install --repofrompath="flightsurf-setup,https://flightsurf.github.io/flightsurf-feeder/rpm/fedora/$(rpm -E %fedora)/$(uname -m)" \
    --repo=flightsurf-setup --setopt=flightsurf-setup.gpgcheck=1 --setopt=flightsurf-setup.repo_gpgcheck=1 \
    --setopt=flightsurf-setup.gpgkey=file:///tmp/RPM-GPG-KEY-flightsurf flightsurf-repository
sudo dnf install flightsurf-feeder
sudo flightsurf-feeder setup
```

Then as above: `flightsurf-feeder status`, `flightsurf-feeder show-uuid`, `sudo dnf upgrade`. `sudo dnf remove
flightsurf-feeder` stops sending and keeps `/etc/flightsurf` and `/var/lib/flightsurf` (settings and UUID);
delete those by hand to remove everything.

# Install with the script

`feed.sh` uses this on systems without packages (and everywhere until the first signed release).

## 1: Find antenna coordinates and elevation

<https://www.freemaptools.com/elevation-finder.htm>

## 2: Install the FlightSurf feed client

```
curl -L -o /tmp/flightsurf-feed.sh https://flightsurf.io/feed.sh
sudo bash /tmp/flightsurf-feed.sh
```

## 3: Check that your feed is working

```
bash /usr/local/share/flightsurf/status.sh
```

If no decoder answers during setup, it offers Retry, Edit source, or Save without
starting.

## 3b: Claim your feeder to see its stats

Show your feeder's UUID:

```
bash /usr/local/share/flightsurf/git/scripts/show-uuid.sh
```

Then sign in at <https://flightsurf.io/feeders> and claim it with the full UUID. You then see its message and
position counts, uptime and range for the last 24 hours and 7 days; nobody else does. A feeder has one owner, so
keep the UUID private.

## 4: Optional: Install [local interface](https://github.com/wiedehopf/tar1090) for your data

The interface will be available at http://192.168.X.XX/flightsurf  
Replace the IP address with the address of your Raspberry Pi.

Install / Update:
```
sudo bash /usr/local/share/flightsurf/git/install-or-update-interface.sh
```
Remove:
```
sudo bash /usr/local/share/tar1090/uninstall.sh flightsurf
```

### Update the feed client without reconfiguring

```
curl -L -o /tmp/update.sh https://raw.githubusercontent.com/flightsurf/flightsurf-feeder/main/update.sh
sudo bash /tmp/update.sh
```

### If you encounter issues, please do a reboot and then supply these logs on the forum or Discord (last 20 lines for each is sufficient):

```
sudo journalctl -u flightsurf-feed --no-pager
sudo journalctl -u flightsurf-mlat --no-pager
```

### Display the configuration

```
cat /etc/default/flightsurf
```

### Use an external source

If your feeder is on a separate device from the one this script is installed.
Edit config `sudo nano /etc/default/flightsurf` and change the IP on the following lines to point to your feeder device's IP:

```
INPUT="127.0.0.1:30005"
...
UAT_INPUT="127.0.0.1:30978"
```
Then restart the feed client:
```
sudo systemctl restart flightsurf-feed
sudo systemctl restart flightsurf-mlat
```

### Revised terms

The feed and MLAT services only send data once the [feeder terms](TERMS.md) are
accepted; otherwise they log why and send nothing. When an update brings a newer
version of the terms, a feeder that accepted an older version keeps sending, and
the update asks for the new version when run in a terminal; or accept them on
their own:

```
sudo bash /usr/local/share/flightsurf/git/configure.sh --terms-only
```

### Changing the configuration

Run the setup again. It shows your current settings, saves only after you confirm,
and keeps every setting it does not ask about. It then restarts the services that are
enabled; disabled or masked services stay as they are. It does not update the client
(use the update command above for that).

```
sudo bash /usr/local/share/flightsurf/git/setup.sh
```

Canceling (Esc, or Cancel on the last screen) changes nothing. Each save keeps the
previous file as `/etc/default/flightsurf.bak-<date>`.

MLAT is switched on or off with `MLAT_ENABLED="true"` or `MLAT_ENABLED="false"`;
any other value keeps MLAT off.

Alternatively edit the config directly and restart the feed client
```
sudo nano /etc/default/flightsurf
sudo systemctl restart flightsurf-feed
sudo systemctl restart flightsurf-mlat
```

### Disable / Enable flightsurf MLAT-results in your main decoder interface (readsb / dump1090-fa)

- Disable:

```
sudo sed --follow-symlinks -i -e 's/RESULTS=.*/RESULTS=""/' /etc/default/flightsurf
sudo systemctl restart flightsurf-mlat
```
- Enable:

```
sudo sed --follow-symlinks -i -e 's/RESULTS=.*/RESULTS="--results beast,connect,127.0.0.1:30104"/' /etc/default/flightsurf
sudo systemctl restart flightsurf-mlat
```

### Other device as a data source (networked standalone receivers):

https://github.com/adsbxchange/wiki/wiki/Datasource-other-device

### Restart the feed client

```
sudo systemctl restart flightsurf-feed
sudo systemctl restart flightsurf-mlat
```

### Show status

```
bash /usr/local/share/flightsurf/status.sh
```

It reports four things separately: whether the service runs, whether receiver data
arrives (the feed client's message count rises over 30 seconds), whether the feed
client reports a connection to the FlightSurf server, and receipt. Receipt cannot
be seen from your receiver: check your feeder page at <https://flightsurf.io/feeders>.
Setup and the update show the same report. The services themselves:

```
sudo systemctl status flightsurf-feed
sudo systemctl status flightsurf-mlat
```

### Removal / disabling the services

```
sudo bash /usr/local/share/flightsurf/uninstall.sh
```

If the above doesn't work, you can just disable the services and the scripts won't run anymore:

```
sudo systemctl disable --now flightsurf-feed
sudo systemctl disable --now flightsurf-mlat
```

# Development

ShellCheck, unit tests and systemd integration tests run in a Debian bookworm container (needs Docker):

```
bash tests/run.sh
```

Packages and their tests: [packaging/README.md](packaging/README.md).
