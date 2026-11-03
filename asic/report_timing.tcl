# Static timing analysis of a flow result. Before placement there are no wire
# delays, so those numbers are optimistic. Run by `make -C asic sta`.
read_liberty /OpenROAD-flow-scripts/flow/platforms/nangate45/lib/NangateOpenCellLibrary_typical.lib
read_db $::env(ODB)
read_sdc $::env(SDC)

report_wns
report_tns
report_checks -path_delay max -format full -fields {fanout}

# Worst paths to distinct endpoints, summarized per module pair by
# asic/path_summary.py.
report_checks -path_delay max -format full -group_path_count 3000 -unique_paths_to_endpoint > $::env(PATHS)
exit
