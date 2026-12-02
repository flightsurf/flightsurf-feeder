# The FlightSurf readsb fork at a pinned commit (packaging/pins.env), network
# only, as a private program. Built by packaging/rpm/build-in-container.sh.
%global debug_package %{nil}

Name:           flightsurf-readsb
Version:        %{fs_version}
Release:        1%{?dist}
Summary:        FlightSurf feed client (private readsb build)
License:        GPL-3.0-or-later AND GPL-2.0-or-later AND BSD-3-Clause
URL:            https://github.com/flightsurf/flightsurf-readsb
Source0:        readsb-%{fs_commit}.tar.gz
Source1:        SOURCE
BuildRequires:  gcc make ncurses-devel zlib-devel libzstd-devel

%description
The readsb build the FlightSurf feeder uses to send ADS-B data to
flightsurf.io, installed under /usr/lib/flightsurf-readsb so it does not
conflict with a decoder already on the system. It has no service of its own:
flightsurf-feeder runs it. Built from the FlightSurf fork of readsb at commit
%{fs_commit}, without SDR support.

%prep
%autosetup -n readsb-%{fs_commit}
cp %{SOURCE1} .

%build
# Fedora links position independent (hardened LDFLAGS): build the objects so.
%make_build AIRCRAFT_HASH_BITS=12 OPTIMIZE=-fPIE READSB_VERSION='"%{fs_upstream} FlightSurf %{fs_commit}"'

%install
install -D -m 0755 readsb %{buildroot}/usr/lib/flightsurf-readsb/readsb

%files
%license LICENSE COPYING
%doc README.md SOURCE
/usr/lib/flightsurf-readsb/

%changelog
* Wed Nov 18 2026 FlightSurf <devs@flightsurf.io> - %{fs_version}-1
- Build of the pinned commit (see SOURCE).
