// Runs Xenia's PowerPC instruction tests (inputs and results recorded on an Xbox 360, BSD licence) through code that
// ReXGlue's code generator made from them. No game code or data. Data format: tekken6-nx tools/ppc_tests/gen_data.py.
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <set>
#include <string>
#include <vector>

#include "ppc_config.h"
#include <rex/ppc.h>

#include "engine.h"

PPCRegister* R(PPCContext& c, int n);
PPCRegister* F(PPCContext& c, int n);
PPCVRegister* V(PPCContext& c, int n);
uint32_t CR(PPCContext& c);
using Fn = void (*)(PPCContext&, uint8_t*);
extern Fn g_fns[];
extern int g_nfns;

namespace {
struct Op {
  uint8_t kind, reg, lane, pad;
  uint32_t pad2;
  uint64_t v;
};
constexpr uint32_t kStart = 0x10000000u;
constexpr size_t kSize = 0x100000;

// The three cases whose expected value is not what the hardware gives (tools/ppc_tests/build_ppc_tests.py, KNOWN).
const std::set<std::string> kKnown = {"fnmsubx.test_3", "fnmsubsx.test_3", "_gen_fctiwz.test_fctiwz_12_cr_GEN"};

void ResetFp() {
#if defined(__aarch64__)
  uint64_t z = 0;
  __asm__ volatile("msr fpcr, %0" ::"r"(z));
  __asm__ volatile("msr fpsr, %0" ::"r"(z));
#else
  _mm_setcsr(0x1F80);
#endif
}
}  // namespace

extern "C" t6_ppc_result t6_ppc_tests(const char* data_path, const char* names_path, const char* report_path) {
  t6_ppc_result res{};
  std::vector<std::string> names;
  {
    std::ifstream f(names_path);
    for (std::string l; std::getline(f, l);) names.push_back(l);
  }
  const int fd = open(data_path, O_RDONLY);
  struct stat st{};
  if (fd < 0 || fstat(fd, &st) != 0 || names.empty()) return res;
  const size_t size = size_t(st.st_size);
  auto* data = static_cast<const uint8_t*>(mmap(nullptr, size, PROT_READ, MAP_PRIVATE, fd, 0));
  close(fd);
  if (data == MAP_FAILED) return res;
  void* mem = nullptr;
  if (posix_memalign(&mem, 0x10000, kSize)) return res;
  auto* window = static_cast<uint8_t*>(mem);
  memset(window, 0, kSize);
  uint8_t* base = window - kStart;
  auto in = [](uint64_t a) { return a >= kStart && a < kStart + kSize; };
  FILE* log = fopen(report_path, "w");
  const auto t0 = std::chrono::steady_clock::now();

  size_t pos = 0;
  for (size_t idx = 0; pos + 8 <= size; ++idx) {
    uint32_t fi, n;
    memcpy(&fi, data + pos, 4);
    memcpy(&n, data + pos + 4, 4);
    pos += 8;
    const auto* ops = reinterpret_cast<const Op*>(data + pos);
    pos += size_t(n) * sizeof(Op);
    if (fi >= uint32_t(g_nfns)) continue;
    ResetFp();
    PPCContext ctx{};
    ctx.fpscr.loadFromHost();
    for (uint32_t i = 0; i < n; i++) {
      const Op& o = ops[i];
      switch (o.kind) {
        case 1: R(ctx, o.reg)->u64 = o.v; break;
        case 2: case 3: F(ctx, o.reg)->u64 = o.v; break;
        case 4: V(ctx, o.reg)->u32[o.lane] = uint32_t(o.v); break;
        case 5: if (in(o.v >> 8)) base[o.v >> 8] = uint8_t(o.v); break;
        case 6: ctx.xer.so = (o.v >> 31) & 1; ctx.xer.ov = (o.v >> 30) & 1; ctx.xer.ca = (o.v >> 29) & 1; break;
        case 7:
          ctx.cr0.set_raw((o.v >> 28) & 0xF); ctx.cr1.set_raw((o.v >> 24) & 0xF);
          ctx.cr2.set_raw((o.v >> 20) & 0xF); ctx.cr3.set_raw((o.v >> 16) & 0xF);
          ctx.cr4.set_raw((o.v >> 12) & 0xF); ctx.cr5.set_raw((o.v >> 8) & 0xF);
          ctx.cr6.set_raw((o.v >> 4) & 0xF); ctx.cr7.set_raw(o.v & 0xF);
          break;
      }
    }
    ++res.run;
    bool bad = false, missing = false;
    try {
      g_fns[fi](ctx, base);
    } catch (const std::exception& e) {  // REX_UNIMPLEMENTED: an instruction the generator does not translate
      missing = true;
      if (log) fprintf(log, "MISSING %s: %s\n", idx < names.size() ? names[idx].c_str() : "?", e.what());
    }
    const std::string& name = idx < names.size() ? names[idx] : names[0];
    for (uint32_t i = 0; i < n && !missing; i++) {
      const Op& o = ops[i];
      uint64_t got = 0, want = o.v;
      switch (o.kind) {
        case 11: got = R(ctx, o.reg)->u64; break;
        case 12: case 13: got = F(ctx, o.reg)->u64; break;
        case 14: got = V(ctx, o.reg)->u32[o.lane]; break;
        case 15: got = in(o.v >> 8) ? base[o.v >> 8] : 0; want = o.v & 0xFF; break;
        case 16: got = CR(ctx); break;
        case 17:
          got = (uint32_t(ctx.xer.so) << 31) | (uint32_t(ctx.xer.ov) << 30) | (uint32_t(ctx.xer.ca) << 29);
          break;
        default: continue;
      }
      if (got != want) {
        if (!bad && log)
          fprintf(log, "FAIL %s: kind %d reg %d got %llX want %llX\n", name.c_str(), o.kind, o.reg,
                  (unsigned long long)got, (unsigned long long)want);
        bad = true;
      }
    }
    for (uint32_t i = 0; i < n; i++)
      if ((ops[i].kind == 5 || ops[i].kind == 15) && in(ops[i].v >> 8)) base[ops[i].v >> 8] = 0;
    if (missing) ++res.missing;
    if (bad) ++(kKnown.count(name) ? res.known : res.failed);
  }
  ResetFp();
  res.passed = res.run - res.failed - res.known - res.missing;
  res.seconds = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
  if (log) {
    fprintf(log, "run %d passed %d failed %d known %d missing %d\n", res.run, res.passed, res.failed, res.known, res.missing);
    fclose(log);
  }
  free(window);
  munmap(const_cast<uint8_t*>(data), size);
  return res;
}
