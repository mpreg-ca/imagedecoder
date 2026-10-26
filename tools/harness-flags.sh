# Sourced: compile flags for building src/ straight against build/fakeroot.
F=${FAKEROOT:-build/fakeroot}
[ -d "$F/lib" ] || { echo "no $F: run the superbuild first" >&2; exit 1; }
INC=""; for d in $(find "$F/include" -maxdepth 1 -type d); do INC="$INC -I$d"; done
LIBS="-L$F/lib -ljxl_dec -ljxl_threads -lhwy -lbrotlidec -lbrotlicommon -lheif -lavif -ldav1d -lde265 -lopenjp2 -luhdr -lwebpdemux -lwebpdecoder -lgif -ltiff -lpng18 -ljpeg -llcms2 -lz -lpthread -lm"
