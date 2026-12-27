// What the pieces of the SDK compiled here need from the parts that are not (from tekken6-nx tools/ppc_tests/nro/stubs.cpp).
#include <chrono>

#include <rex/chrono/clock.h>
#include <rex/logging/api.h>

namespace rex::chrono {
uint64_t Clock::QueryGuestTickCount() {
  using namespace std::chrono;
  return uint64_t(duration_cast<nanoseconds>(steady_clock::now().time_since_epoch()).count()) / 20;
}
}  // namespace rex::chrono

namespace rex {
LogCategoryId RegisterLogCategory(const char*) { return LogCategoryId(0); }
spdlog::logger* GetLoggerRaw(LogCategoryId) { return nullptr; }
}  // namespace rex

extern "C" void rex_spin_hint(void) {}

#include <rex/sys_counters.h>
namespace rex::syscount {  // the SDK's counters of system calls (measurement only)
void Census(unsigned, uint64_t) {}
void CensusSite(unsigned) {}
}  // namespace rex::syscount
