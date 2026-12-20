module airgapai/egress

go 1.27

toolchain go1.27.5

require airgapai/probe v0.0.0

// The probe's result names, from this repository, not a download.
replace airgapai/probe => ../probe
