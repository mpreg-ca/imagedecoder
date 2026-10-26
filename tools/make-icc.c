// make-icc <dir>: writes gbr.icc (sRGB with red and blue primaries swapped) and
// gray10.icc (gray, gamma 1.0), so ICC transforms visibly move pixels.
#include <lcms2.h>
#include <stdio.h>
int main(int argc, char **argv) {
  char p[4096];
  cmsCIExyY d65 = {0.3127, 0.3290, 1};
  cmsCIExyYTRIPLE gbr = {{0.15, 0.06, 1}, {0.30, 0.60, 1}, {0.64, 0.33, 1}};
  cmsToneCurve *srgb = cmsBuildParametricToneCurve(NULL, 4, (double[]){2.4, 1 / 1.055, 0.055 / 1.055, 1 / 12.92, 0.04045});
  cmsToneCurve *c3[3] = {srgb, srgb, srgb};
  snprintf(p, sizeof p, "%s/gbr.icc", argv[1]);
  if (!cmsSaveProfileToFile(cmsCreateRGBProfile(&d65, &gbr, c3), p)) return 1;
  snprintf(p, sizeof p, "%s/gray10.icc", argv[1]);
  return !cmsSaveProfileToFile(cmsCreateGrayProfile(&d65, cmsBuildGamma(NULL, 1.0)), p);
}
