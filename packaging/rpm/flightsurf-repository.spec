# The FlightSurf DNF repository and the key its packages and metadata are
# signed with. A new address or key arrives as an update of this package.
Name:           flightsurf-repository
Version:        %{fs_version}
Release:        1%{?dist}
Summary:        FlightSurf package repository configuration and signing key
License:        MIT
URL:            https://github.com/flightsurf/flightsurf-feeder
Source0:        flightsurf.repo
Source1:        RPM-GPG-KEY-flightsurf
BuildArch:      noarch

%description
Adds the FlightSurf DNF repository (/etc/yum.repos.d/flightsurf.repo), with
signature checks of packages and metadata, and its public key
(/etc/pki/rpm-gpg/RPM-GPG-KEY-flightsurf).

%install
install -D -m 0644 %{SOURCE0} %{buildroot}%{_sysconfdir}/yum.repos.d/flightsurf.repo
install -D -m 0644 %{SOURCE1} %{buildroot}%{_sysconfdir}/pki/rpm-gpg/RPM-GPG-KEY-flightsurf

%files
%config(noreplace) %{_sysconfdir}/yum.repos.d/flightsurf.repo
%{_sysconfdir}/pki/rpm-gpg/RPM-GPG-KEY-flightsurf

%changelog
* Wed Nov 18 2026 FlightSurf <devs@flightsurf.io> - %{fs_version}-1
- Packaged for Fedora.
