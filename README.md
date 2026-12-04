puppet-sunet
===========

Various utilities for SUNET ops 


[Debian 13 Podman and SELinux setup](docs/podman2-lockdown.md)

`include sunet::podman2` configures the public SUNET APT repository, installs
the runtime and SELinux tools, and provisions the locked rootless account.
Activation crosses a reboot boundary using the host's existing reboot policy;
Puppet completes enforcement and runtime enrollment on its next run.
Podman2 now supports Debian 13 amd64 only. The linked guide includes application
lockdown, package pinning and the obsolete-file cleanup list.
