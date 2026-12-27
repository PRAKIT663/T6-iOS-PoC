// The Metal self test alone, for the simulator (simctl spawn) and macOS: argv[1] = the folder with the metallibs.
#include <cstdio>
#include <vector>
#include "engine.h"
int main(int, char** v) {
  int bad = 0;
  for (int h : {480, 540, 720, 1080}) {
    std::vector<uint8_t> px(size_t((h * 16 / 9 + 1) & ~1) * h * 4);
    char t[512] = "";
    printf("start %d\n", h); fflush(stdout);
    const int ok = t6_render_selftest(v[1], h, px.data(), t, 512);
    printf("%s METAL: %s\n", ok ? "PASS" : "FAIL", t); fflush(stdout);
    bad += !ok;
  }
  return bad;
}
