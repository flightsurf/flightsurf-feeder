# The FlightSurf mlat-client fork at a pinned commit (packaging/pins.env), as a
# private program with its own module directory.
%global debug_package %{nil}
%global libdir /usr/lib/flightsurf-mlat-client

Name:           flightsurf-mlat-client
Version:        %{fs_version}
Release:        1%{?dist}
Summary:        FlightSurf MLAT client (private mlat-client build)
License:        GPL-3.0-or-later
URL:            https://github.com/flightsurf/flightsurf-mlat-client
Source0:        mlat-client-%{fs_commit}.tar.gz
Source1:        SOURCE
Source2:        mlat-client.launcher
BuildRequires:  gcc python3-devel python3-setuptools
# asyncore left the standard library in Python 3.12.
Requires:       python3-pyasyncore
Requires:       python(abi) = %{python3_version}

%description
The mlat-client build the FlightSurf feeder uses for multilateration
(MLAT), installed under %{libdir}, so it does not
conflict with another mlat-client.
flightsurf-feeder runs it when MLAT is on. Built from the FlightSurf fork of
mlat-client at commit %{fs_commit}.

%prep
%autosetup -n mlat-client-%{fs_commit}
cp %{SOURCE1} .

%build
%{python3} setup.py build

%install
mkdir -p %{buildroot}%{libdir}/bin
cp -r build/lib*/* %{buildroot}%{libdir}/
install -m 0755 build/scripts-*/mlat-client %{buildroot}%{libdir}/bin/mlat-client
install -m 0755 %{SOURCE2} %{buildroot}%{libdir}/mlat-client
# A module, not a script.
sed -i '1{/^#!/d}' %{buildroot}%{libdir}/mlat/client/options.py

%files
%license COPYING
%doc README.md SOURCE
%{libdir}/

%changelog
* Wed Nov 18 2026 FlightSurf <devs@flightsurf.io> - %{fs_version}-1
- Packaged for Fedora.
