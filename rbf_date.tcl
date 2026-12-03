# Post-flow script: copy the compiled core to output_files/<revision>_YYYYMMDD.rbf,
# the dated name MiSTer expects in _Console. Run by Quartus at the end of a
# compile (POST_FLOW_SCRIPT_FILE in MiSTeRocket.qsf).
#
# The copy is made only if this compile wrote a new .rbf: it must be newer
# than the synthesis summary written at the start of the same compile, so a
# failed compile doesn't put today's date on an old core.

set revision [lindex $quartus(args) 2]
set rbf [file join output_files "$revision.rbf"]
set map [file join output_files "$revision.map.summary"]

if {[file exists $rbf] && [file exists $map] && [file mtime $rbf] >= [file mtime $map]} {
	set dated [file join output_files "${revision}_[clock format [file mtime $rbf] -format %Y%m%d].rbf"]
	file copy -force $rbf $dated
	post_message "Copied $rbf to $dated"
} else {
	post_message "No new $rbf from this compile: no dated copy made"
}
