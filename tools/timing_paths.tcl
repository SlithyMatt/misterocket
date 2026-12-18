# Report the slowest setup paths of a compiled core, for when it misses timing:
#   quartus_sta -t tools/timing_paths.tcl
# writes output_files/timing_paths.txt.
project_open MiSTeRocket
create_timing_netlist
read_sdc
update_timing_netlist
report_timing -setup -npaths 60 -nworst 1 -detail summary -file output_files/timing_paths.txt
report_timing -setup -npaths 6 -nworst 1 -detail full_path -append -file output_files/timing_paths.txt
project_close
