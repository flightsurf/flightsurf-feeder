# flightsurf-feeder for Fedora: the same scripts and paths as the Debian
# package. Installing starts nothing; "flightsurf-feeder setup" does.
# RPM has no purge: removing keeps /etc/flightsurf and /var/lib/flightsurf
# (settings and UUID); delete them by hand to clean up.

Name:           flightsurf-feeder
Version:        %{fs_version}
Release:        1%{?dist}
Summary:        Share ADS-B data from your receiver with FlightSurf
License:        MIT
URL:            https://github.com/flightsurf/flightsurf-feeder
Source0:        flightsurf-feeder-%{fs_version}.tar.gz
BuildArch:      noarch
BuildRequires:  systemd-rpm-macros
Requires:       bash newt systemd
Requires:       flightsurf-readsb >= 3.16.21
Recommends:     flightsurf-mlat-client
%{?systemd_requires}

%description
Sends the aircraft messages your ADS-B decoder receives to flightsurf.io, and
optionally takes part in MLAT. Installing sends nothing: run
"sudo flightsurf-feeder setup" to accept the FlightSurf feeder terms, choose
the data source and MLAT, and start feeding. A feeder installed with the
FlightSurf scripts is migrated (UUID, settings, service state).

%prep
%autosetup -n flightsurf-feeder-%{fs_version}

%build

%install
L=%{buildroot}/usr/lib/flightsurf-feeder
install -D -m 0755 configure.sh create-uuid.sh packaging/feeder/migrate.sh -t $L
install -D -m 0755 scripts/flightsurf-lib.sh scripts/flightsurf-feed.sh scripts/flightsurf-mlat.sh \
    scripts/render-terms.sh scripts/show-uuid.sh scripts/status.sh packaging/feeder/flightsurf-paths.sh -t $L/scripts
install -D -m 0755 packaging/feeder/flightsurf-feeder %{buildroot}%{_sbindir}/flightsurf-feeder
install -D -m 0644 TERMS.md %{buildroot}%{_datadir}/flightsurf-feeder/TERMS.md
ln -s ../../share/flightsurf-feeder/TERMS.md $L/TERMS.md
install -D -m 0644 packaging/feeder/feeder.conf %{buildroot}%{_datadir}/flightsurf-feeder/feeder.conf.default
for unit in flightsurf-feed flightsurf-mlat; do
    install -D -m 0644 debian/flightsurf-feeder.$unit.service %{buildroot}%{_unitdir}/$unit.service
done
install -D -m 0644 packaging/rpm/flightsurf-feeder.sysusers %{buildroot}%{_sysusersdir}/flightsurf-feeder.conf
install -d -m 0755 %{buildroot}%{_sharedstatedir}/flightsurf %{buildroot}%{_sysconfdir}/flightsurf

%post
# The settings file is created here and not owned by the package, so removing
# the package never renames or deletes it.
[ -e /etc/flightsurf/feeder.conf ] || install -m 0644 %{_datadir}/flightsurf-feeder/feeder.conf.default /etc/flightsurf/feeder.conf
if [ $1 -eq 1 ]; then
    bash /usr/lib/flightsurf-feeder/migrate.sh --if-needed || \
        echo "flightsurf-feeder: the migration reported errors; retry with: sudo flightsurf-feeder migrate"
fi
%systemd_post flightsurf-feed.service flightsurf-mlat.service
# A fresh install that is not set up yet (a migrated script install is).
if [ $1 -eq 1 ] && [ ! -e /var/lib/flightsurf/setup-done ]; then
    echo "flightsurf-feeder is installed. Next: sudo flightsurf-feeder setup"
fi

%posttrans
# Running services (a migrated script install) restart with the new files.
if [ -d /run/systemd/system ]; then
    systemctl daemon-reload || :
    for unit in flightsurf-feed.service flightsurf-mlat.service; do
        systemctl is-active --quiet $unit && systemctl restart $unit || :
    done
fi

%preun
%systemd_preun flightsurf-feed.service flightsurf-mlat.service
[ $1 -ne 0 ] || rm -f /var/lib/flightsurf/setup-done

%postun
%systemd_postun_with_restart flightsurf-feed.service flightsurf-mlat.service

%files
%license LICENSE.md
%doc README.md
%{_sbindir}/flightsurf-feeder
/usr/lib/flightsurf-feeder/
%{_datadir}/flightsurf-feeder/
%{_unitdir}/flightsurf-feed.service
%{_unitdir}/flightsurf-mlat.service
%{_sysusersdir}/flightsurf-feeder.conf
%dir %{_sharedstatedir}/flightsurf
%dir %{_sysconfdir}/flightsurf

%changelog
* Wed Nov 18 2026 FlightSurf <devs@flightsurf.io> - %{fs_version}-1
- Packaged for Fedora.
