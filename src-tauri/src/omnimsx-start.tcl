# Sent to openMSX over -control when it has started, one command per line:
# with a controller attached it leaves the display and the power off. Its
# renderer is then "uninitialized" (not "none"), so it is always set, to the
# default one. scripts/check-desktop-start.sh runs these lines in CI.
openmsx_update enable setting
catch {openmsx_update enable status}
set renderer [lindex [openmsx_info setting renderer] 1]
set power on
