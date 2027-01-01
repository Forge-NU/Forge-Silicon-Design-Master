; Headless Virtuoso check run by "forge doctor --run" from the workspace:
; every library in cds.lib must resolve to a readable library folder.
; Virtuoso drops a DEFINE whose folder does not exist from ddGetLibList and
; only warns in CDS.log ("The directory: ... does not exist"); doctor reads
; those warnings too. Markers are built with strcat so that the echo of this
; file in CDS.log (lines starting "\i") never contains them.
let((libs missing)
  libs = ddGetLibList()
  missing = setof(l libs
    !isDir(l~>readPath) ||
    !(isFile(strcat(l~>readPath "/cdsinfo.tag")) || isFile(strcat(l~>readPath "/.oalib"))))
  foreach(l missing
    printf("%s %s %L\n" strcat("FORGE_LIBCHECK_" "MISSING") l~>name l~>readPath))
  if(missing == nil && libs then
    printf("%s %d libraries\n" strcat("FORGE_LIBCHECK_" "PASS") length(libs))
  )
)
exit()
