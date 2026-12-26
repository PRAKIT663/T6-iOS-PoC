// The guest memory layout ReXGlue uses (sdk/src/system/xmemory.cpp), made with the SDK's own functions
// (sdk/src/core/memory_posix.cpp, patched for iOS): one shared object of 4.5 GB, mapped at the guest's views inside one
// reservation. Checks what the runtime needs from it: aliases, protection, and that untouched memory costs nothing.
#include <mach/mach.h>
#include <sys/mman.h>

#include <cstdarg>
#include <cstdio>
#include <cstring>

#include <rex/memory/utils.h>

#include "engine.h"

namespace {
struct View { uint64_t start, last, offset; };
// xmemory.cpp, map_info. Its view at 0xE0000000 has offset 0x100001000, which 16 KB pages round down: the generated code
// then adds 0x1000 to addresses from 0xE0000000 (REX_PHYS_HOST_OFFSET), as on Windows.
constexpr View kViews[] = {
    {0x00000000ull, 0x3FFFFFFFull, 0x00000000ull},   {0x40000000ull, 0x7EFFFFFFull, 0x40000000ull},
    {0x7F000000ull, 0x7FFFFFFFull, 0x100000000ull},  {0x80000000ull, 0x8FFFFFFFull, 0x80000000ull},
    {0x90000000ull, 0x9FFFFFFFull, 0x80000000ull},   {0xA0000000ull, 0xBFFFFFFFull, 0x100000000ull},
    {0xC0000000ull, 0xDFFFFFFFull, 0x100000000ull},  {0xE0000000ull, 0xFFFFFFFFull, 0x100000000ull},
    {0x100000000ull, 0x11FFFFFFFull, 0x100000000ull},
};
uint64_t Footprint() {
  task_vm_info_data_t info{};
  mach_msg_type_number_t n = TASK_VM_INFO_COUNT;
  return task_info(mach_task_self(), TASK_VM_INFO, reinterpret_cast<task_info_t>(&info), &n) == KERN_SUCCESS
             ? info.phys_footprint : 0;
}
}  // namespace

extern "C" int t6_memory_test(char* text, int size) {
  using namespace rex::memory;
  auto say = [&](int ok, const char* f, ...) {
    va_list a;
    va_start(a, f);
    vsnprintf(text, size_t(size), f, a);
    va_end(a);
    return ok;
  };
  const size_t page = page_size();
  const size_t total = 0x120000000ull + page;
  const uint64_t before = Footprint();
  const auto handle = CreateFileMappingHandle("t6poc", total, PageAccess::kReadWrite, false);
  if (handle == kFileMappingHandleInvalid) return say(0, "CreateFileMappingHandle(4.5 GB) failed");
  auto* base = static_cast<uint8_t*>(mmap(nullptr, total, PROT_NONE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0));
  if (base == MAP_FAILED) return say(0, "reserving 4.5 GB of addresses failed");
  for (const View& v : kViews)
    if (MapFileView(handle, base + v.start, size_t(v.last - v.start + 1), PageAccess::kReadWrite, size_t(v.offset)) !=
        base + v.start)
      return say(0, "MapFileView failed at guest %llX", (unsigned long long)v.start);
  // One physical page, written through one view and read through the others.
  const uint32_t a = 0x01234000;
  volatile uint32_t* w = reinterpret_cast<uint32_t*>(base + 0xA0000000ull + a);
  *w = 0x54365036;
  for (uint64_t v : {0xC0000000ull, 0xE0000000ull, 0x100000000ull})
    if (*reinterpret_cast<volatile uint32_t*>(base + v + a) != 0x54365036)
      return say(0, "the view at %llX does not alias", (unsigned long long)v);
  // Read-only and back, as the write watch does.
  uint8_t* watched = base + 0xC0000000ull + (a & ~(page - 1));
  if (!Protect(watched, page, PageAccess::kReadOnly, nullptr)) return say(0, "Protect(read-only) failed");
  size_t len = page;
  PageAccess now{};
  if (!QueryProtect(watched, len, now) || now != PageAccess::kReadOnly) return say(0, "QueryProtect is wrong");
  if (!Protect(watched, page, PageAccess::kReadWrite, nullptr)) return say(0, "Protect(read-write) failed");
  const uint64_t after = Footprint();
  munmap(base, total);
  CloseFileMappingHandle(handle, "t6poc");
  return say(1, "4.5 GB / 9 views, page %zu KB, uses %.1f MB", page >> 10, double(after - before) / 1048576.0);
}
