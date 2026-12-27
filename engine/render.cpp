// A frame through plume's Metal back end with Renut's own host shaders (app/src/renut_engine/gpu/shaders/host: HLSL ->
// SPIR-V by DXC -> MSL by SPIRV-Cross -> metallib): a scene off screen at the chosen height (overlay_vs / overlay_ps,
// bindless texture and sampler tables, push constants), then present_vs / present_ps to the screen.
// The scene is made here: a test pattern, no game data.
#include <chrono>
#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <string>
#include <vector>

#include "plume_render_interface.h"

#include "engine.h"

using namespace plume;
namespace plume {
extern std::unique_ptr<RenderInterface> CreateMetalInterface();
}

namespace {
struct Push {  // shaders/host/utility.hlsli, UtilityPush
  float scale[2], translate[2];
  uint32_t texture, sampler;
  float param0, param1;
};
struct Vertex { float x, y, u, v; uint32_t rgba; };

constexpr uint32_t kTextures = 8192, kSamplers = 256;  // the size of Renut's texture table
constexpr uint32_t kPatternSlot = 1, kWhiteSlot = 5000, kSceneSlot = 8191;  // far slots on purpose
constexpr auto kSceneFormat = RenderFormat::R8G8B8A8_UNORM;
constexpr auto kScreenFormat = RenderFormat::B8G8R8A8_UNORM;
constexpr uint32_t kMaxVertices = 6 * 512;

std::string Error;

struct Core {
  std::vector<std::vector<char>> libraries;  // plume's MetalShader does not copy the bytes: they must outlive the shaders
  std::unique_ptr<RenderInterface> api;
  std::unique_ptr<RenderDevice> device;
  std::unique_ptr<RenderCommandQueue> queue;
  std::unique_ptr<RenderCommandList> list;
  std::unique_ptr<RenderCommandFence> fence;
  std::unique_ptr<RenderDescriptorSet> textures, samplers;
  std::unique_ptr<RenderPipelineLayout> layout;
  std::unique_ptr<RenderPipeline> scene_pipeline, present_pipeline;
  std::unique_ptr<RenderSampler> linear;
  std::unique_ptr<RenderTexture> pattern, white, scene;
  std::unique_ptr<RenderFramebuffer> scene_fb;
  std::unique_ptr<RenderBuffer> vertices;
  uint32_t width = 0, height = 0;

  std::unique_ptr<RenderShader> Shader(const std::string& dir, const char* name) {
    std::ifstream f(dir + "/" + name + ".metallib", std::ios::binary);
    std::vector<char> b((std::istreambuf_iterator<char>(f)), {});
    if (b.empty()) {
      Error = std::string(name) + ".metallib is missing";
      return nullptr;
    }
    libraries.push_back(std::move(b));
    const auto& kept = libraries.back();
    return device->createShader(kept.data(), kept.size(), "main0", RenderShaderFormat::METAL);
  }

  void Submit() {
    const RenderCommandList* l = list.get();
    queue->executeCommandLists(l, fence.get());
    queue->waitForCommandFence(fence.get());
  }

  std::unique_ptr<RenderTexture> Texture(uint32_t w, uint32_t h, const uint32_t* px) {
    auto t = device->createTexture(RenderTextureDesc::Texture2D(w, h, 1, kSceneFormat));
    auto up = device->createBuffer(RenderBufferDesc::UploadBuffer(uint64_t(w) * h * 4));
    memcpy(up->map(), px, size_t(w) * h * 4);
    up->unmap();
    list->begin();
    list->barriers(RenderBarrierStage::COPY, RenderTextureBarrier(t.get(), RenderTextureLayout::COPY_DEST));
    list->copyTextureRegion(RenderTextureCopyLocation::Subresource(t.get()),
                            RenderTextureCopyLocation::PlacedFootprint(up.get(), kSceneFormat, w, h, 1, w));
    list->barriers(RenderBarrierStage::GRAPHICS, RenderTextureBarrier(t.get(), RenderTextureLayout::SHADER_READ));
    list->end();
    Submit();
    return t;
  }

  bool Create(const std::string& dir, uint32_t h) {
    height = h;
    width = (h * 16 / 9 + 1) & ~1u;
    api = CreateMetalInterface();
    device = api ? api->createDevice() : nullptr;
    if (!device) return Error = "no Metal device", false;
    queue = device->createCommandQueue(RenderCommandListType::DIRECT);
    list = queue->createCommandList();
    fence = device->createCommandFence();

    // As Renut's BuildUtilityLayout (backend/video.cpp).
    RenderDescriptorSetBuilder tb, sb;
    tb.begin(); tb.addTexture(0, kTextures); tb.end(true, kTextures);
    sb.begin(); sb.addSampler(0, kSamplers); sb.end(true, kSamplers);
    textures = tb.create(device.get());
    samplers = sb.create(device.get());
    RenderPipelineLayoutBuilder lb;
    lb.begin(false, true);
    lb.addDescriptorSet(tb);
    lb.addDescriptorSet(sb);
    lb.addPushConstant(0, 2, sizeof(Push), RenderShaderStageFlag::VERTEX | RenderShaderStageFlag::PIXEL);
    lb.end();
    layout = lb.create(device.get());

    RenderSamplerDesc sd;
    sd.addressU = sd.addressV = sd.addressW = RenderTextureAddressMode::CLAMP;
    sd.maxAnisotropy = 1;
    linear = device->createSampler(sd);

    auto ovs = Shader(dir, "overlay_vs"), ops = Shader(dir, "overlay_ps");
    auto pvs = Shader(dir, "present_vs"), pps = Shader(dir, "present_ps");
    if (!ovs || !ops || !pvs || !pps) return false;
    const RenderInputSlot slot(0, sizeof(Vertex));
    const RenderInputElement elements[] = {
        RenderInputElement("POSITION", 0, 0, RenderFormat::R32G32_FLOAT, 0, 0),
        RenderInputElement("TEXCOORD", 0, 1, RenderFormat::R32G32_FLOAT, 0, 8),
        RenderInputElement("COLOR", 0, 2, RenderFormat::R8G8B8A8_UNORM, 0, 16),
    };
    RenderGraphicsPipelineDesc d;
    d.pipelineLayout = layout.get();
    d.renderTargetCount = 1;
    d.primitiveTopology = RenderPrimitiveTopology::TRIANGLE_LIST;
    d.inputSlots = &slot; d.inputSlotsCount = 1;
    d.inputElements = elements; d.inputElementsCount = 3;
    d.vertexShader = ovs.get(); d.pixelShader = ops.get();
    d.renderTargetFormat[0] = kSceneFormat;
    d.renderTargetBlend[0] = RenderBlendDesc::AlphaBlend();
    scene_pipeline = device->createGraphicsPipeline(d);
    d.inputSlots = nullptr; d.inputSlotsCount = 0; d.inputElements = nullptr; d.inputElementsCount = 0;
    d.vertexShader = pvs.get(); d.pixelShader = pps.get();
    d.renderTargetFormat[0] = kScreenFormat;
    d.renderTargetBlend[0] = RenderBlendDesc::Copy();
    present_pipeline = device->createGraphicsPipeline(d);
    if (!scene_pipeline || !present_pipeline) return Error = "pipeline creation failed", false;

    std::vector<uint32_t> px(64 * 64);
    for (uint32_t y = 0; y < 64; y++)
      for (uint32_t x = 0; x < 64; x++) px[y * 64 + x] = ((x / 8 + y / 8) & 1) ? 0xFFFFFFFFu : 0xFF909090u;
    pattern = Texture(64, 64, px.data());
    const uint32_t one = 0xFFFFFFFFu;
    white = Texture(1, 1, &one);
    scene = device->createTexture(RenderTextureDesc::ColorTarget(width, height, kSceneFormat));
    const RenderTexture* target = scene.get();
    scene_fb = device->createFramebuffer(RenderFramebufferDesc(&target, 1));
    textures->setTexture(kPatternSlot, pattern.get(), RenderTextureLayout::SHADER_READ);
    textures->setTexture(kWhiteSlot, white.get(), RenderTextureLayout::SHADER_READ);
    textures->setTexture(kSceneSlot, scene.get(), RenderTextureLayout::SHADER_READ);
    samplers->setSampler(0, linear.get());
    vertices = device->createBuffer(RenderBufferDesc::VertexBuffer(kMaxVertices * sizeof(Vertex), RenderHeapType::UPLOAD));
    return true;
  }

  void Bind(const RenderFramebuffer* fb, uint32_t w, uint32_t h, const RenderPipeline* p) {
    list->setFramebuffer(fb);
    list->setViewports(RenderViewport(0.0f, 0.0f, float(w), float(h)));
    list->setScissors(RenderRect(0, 0, int32_t(w), int32_t(h)));
    list->setGraphicsPipelineLayout(layout.get());
    list->setPipeline(p);
    list->setGraphicsDescriptorSet(textures.get(), 0);
    list->setGraphicsDescriptorSet(samplers.get(), 1);
  }

  // The scene in units of a 1280 x 720 screen, whatever the target's size.
  void Scene(float t, float px, float py, uint32_t buttons) {
    std::vector<Vertex> v, w;
    auto quad = [](std::vector<Vertex>& out, float cx, float cy, float hx, float hy, float a, uint32_t c) {
      const float s = std::sin(a), k = std::cos(a);
      auto p = [&](float x, float y, float u, float q) {
        out.push_back({cx + x * k - y * s, cy + x * s + y * k, u, q, c});
      };
      p(-hx, -hy, 0, 0); p(hx, -hy, 1, 0); p(-hx, hy, 0, 1);
      p(hx, -hy, 1, 0); p(hx, hy, 1, 1); p(-hx, hy, 0, 1);
    };
    // Known corners for the self test: red top left, green top right, blue bottom left.
    quad(w, 40, 40, 40, 40, 0, 0xFF0000FFu);
    quad(w, 1240, 40, 40, 40, 0, 0xFF00FF00u);
    quad(w, 40, 680, 40, 40, 0, 0xFFFF0000u);
    for (int i = 0; i < 48; i++) {
      const float a = t * 0.7f + i * 0.1309f;
      quad(v, 640 + 300 * std::cos(a), 360 + 220 * std::sin(a * 2), 26, 26, a * 3,
           0xFF000000u | (0x40 + i * 4) << 16 | 0xA0 << 8 | (0xFF - i * 4));
    }
    quad(v, 640 + px * 400, 360 + py * 240, 70, 70, t, buttons ? 0xFF30C0FFu : 0xFFFFFFFFu);
    for (int i = 0; i < 16; i++)
      if (buttons >> i & 1) quad(w, 300 + i * 45.0f, 690, 16, 16, 0, 0xFF30C0FFu);
    auto* out = static_cast<Vertex*>(vertices->map());
    memcpy(out, w.data(), w.size() * sizeof(Vertex));
    memcpy(out + w.size(), v.data(), v.size() * sizeof(Vertex));
    vertices->unmap();

    list->barriers(RenderBarrierStage::GRAPHICS, RenderTextureBarrier(scene.get(), RenderTextureLayout::COLOR_WRITE));
    Bind(scene_fb.get(), width, height, scene_pipeline.get());
    list->clearColor(0, RenderColor(0.0f, 0.0f, 0.2f, 1.0f));
    const RenderVertexBufferView view(vertices.get(), kMaxVertices * sizeof(Vertex));
    const RenderInputSlot slot(0, sizeof(Vertex));
    list->setVertexBuffers(0, &view, 1, &slot);
    // SPIRV-Cross flips y for Metal: plus DXC's -fvk-invert-y these shaders take Direct3D's clip space.
    Push p{{2.0f / 1280, -2.0f / 720}, {-1, 1}, kWhiteSlot, 0, 1, 0};
    list->setGraphicsPushConstants(0, &p);
    list->drawInstanced(uint32_t(w.size()), 1, 0, 0);
    p.texture = kPatternSlot;
    list->setGraphicsPushConstants(0, &p);
    list->drawInstanced(uint32_t(v.size()), 1, uint32_t(w.size()), 0);
    list->barriers(RenderBarrierStage::GRAPHICS, RenderTextureBarrier(scene.get(), RenderTextureLayout::SHADER_READ));
  }

  void Present(const RenderFramebuffer* fb, uint32_t w, uint32_t h) {
    Bind(fb, w, h, present_pipeline.get());
    const Push p{{1, 1}, {0, 0}, kSceneSlot, 0, 1, 0};
    list->setGraphicsPushConstants(0, &p);
    list->drawInstanced(3, 1, 0, 0);
  }

  std::vector<uint8_t> Read(RenderTexture* t, RenderFormat f, uint32_t w, uint32_t h) {
    const uint32_t row = (w + 63) & ~63u;
    auto rb = device->createBuffer(RenderBufferDesc::ReadbackBuffer(uint64_t(row) * h * 4));
    list->begin();
    list->barriers(RenderBarrierStage::COPY, RenderTextureBarrier(t, RenderTextureLayout::COPY_SOURCE));
    list->copyTextureRegion(RenderTextureCopyLocation::PlacedFootprint(rb.get(), f, w, h, 1, row),
                            RenderTextureCopyLocation::Subresource(t));
    list->end();
    Submit();
    std::vector<uint8_t> out(size_t(w) * h * 4);
    const auto* s = static_cast<const uint8_t*>(rb->map());
    for (uint32_t y = 0; y < h; y++) memcpy(&out[size_t(y) * w * 4], s + size_t(y) * row * 4, size_t(w) * 4);
    rb->unmap();
    return out;
  }
};
}  // namespace

struct t6_renderer {
  Core core;
  std::unique_ptr<RenderSwapChain> chain;
  std::vector<std::unique_ptr<RenderCommandSemaphore>> acquire, release;
};

static void Say(char* text, int size, const char* f, ...) {
  va_list a;
  va_start(a, f);
  vsnprintf(text, size_t(size), f, a);
  va_end(a);
}

extern "C" t6_renderer* t6_renderer_create(void* view, void* layer, const char* dir, int height, char* text, int size) {
  auto r = std::make_unique<t6_renderer>();
  if (!r->core.Create(dir, uint32_t(height))) return Say(text, size, "%s", Error.c_str()), nullptr;
  r->chain = r->core.queue->createSwapChain(RenderSwapChainDesc(RenderWindow{view, layer}, kScreenFormat, 3));
  r->chain->resize();
  for (int i = 0; i < 3; i++) {
    r->acquire.push_back(r->core.device->createCommandSemaphore());
    r->release.push_back(r->core.device->createCommandSemaphore());
  }
  Say(text, size, "%s, %ux%u -> %ux%u", r->core.device->getDescription().name.c_str(), r->core.width, r->core.height,
      r->chain->getWidth(), r->chain->getHeight());
  return r.release();
}

extern "C" int t6_renderer_frame(t6_renderer* r, float t, float x, float y, uint32_t buttons) {
  if (r->chain->needsResize() && !r->chain->resize()) return 0;
  static uint32_t frame = 0;
  RenderCommandSemaphore* wait = r->acquire[frame++ % 3].get();
  uint32_t i = 0;
  if (!r->chain->acquireTexture(wait, &i)) return 0;
  RenderTexture* back = r->chain->getTexture(i);
  const RenderTexture* target = back;
  auto fb = r->core.device->createFramebuffer(RenderFramebufferDesc(&target, 1));
  auto& list = r->core.list;
  list->begin();
  r->core.Scene(t, x, y, buttons);
  list->barriers(RenderBarrierStage::GRAPHICS, RenderTextureBarrier(back, RenderTextureLayout::COLOR_WRITE));
  r->core.Present(fb.get(), r->chain->getWidth(), r->chain->getHeight());
  list->barriers(RenderBarrierStage::NONE, RenderTextureBarrier(back, RenderTextureLayout::PRESENT));
  list->end();
  const RenderCommandList* l = list.get();
  RenderCommandSemaphore* done = r->release[i].get();
  r->core.queue->executeCommandLists(&l, 1, &wait, 1, &done, 1, r->core.fence.get());
  r->chain->present(i, &done, 1);
  r->core.queue->waitForCommandFence(r->core.fence.get());
  return 1;
}

extern "C" void t6_renderer_destroy(t6_renderer* r) { delete r; }

extern "C" int t6_render_selftest(const char* dir, int h, uint8_t* rgba, char* text, int size) {
  Core c;
  if (!c.Create(dir, uint32_t(h))) return Say(text, size, "%s", Error.c_str()), 0;
  auto out = c.device->createTexture(RenderTextureDesc::ColorTarget(c.width, c.height, kScreenFormat));
  const RenderTexture* target = out.get();
  auto fb = c.device->createFramebuffer(RenderFramebufferDesc(&target, 1));
  const auto t0 = std::chrono::steady_clock::now();
  c.list->begin();
  c.Scene(0.8f, 0, 0, 0x5);
  c.list->barriers(RenderBarrierStage::GRAPHICS, RenderTextureBarrier(out.get(), RenderTextureLayout::COLOR_WRITE));
  c.Present(fb.get(), c.width, c.height);
  c.list->end();
  c.Submit();
  const double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
  auto scene = c.Read(c.scene.get(), kSceneFormat, c.width, c.height);
  auto final = c.Read(out.get(), kScreenFormat, c.width, c.height);
  for (size_t i = 0; i < final.size(); i += 4) std::swap(final[i], final[i + 2]);
  if (rgba) memcpy(rgba, final.data(), final.size());
  struct { const char* what; float x, y; int r, g, b; } want[] = {
      {"top left", 40, 40, 255, 0, 0}, {"top right", 1240, 40, 0, 255, 0},
      {"bottom left", 40, 680, 0, 0, 255}, {"background", 1240, 680, 0, 0, 51}};
  for (int pass = 0; pass < 2; pass++)
    for (auto& w : want) {
      const auto& img = pass ? final : scene;
      const size_t x = size_t(w.x * float(c.width) / 1280), y = size_t(w.y * float(c.height) / 720);
      const uint8_t* p = &img[(y * c.width + x) * 4];
      if (std::abs(p[0] - w.r) > 2 || std::abs(p[1] - w.g) > 2 || std::abs(p[2] - w.b) > 2)
        return Say(text, size, "%ux%u %s pass, %s: got %d %d %d, want %d %d %d", c.width, c.height,
                   pass ? "present" : "scene", w.what, p[0], p[1], p[2], w.r, w.g, w.b), 0;
    }
  Say(text, size, "%s %ux%u, 2 passes, 8 points right, %.2f ms", c.device->getDescription().name.c_str(), c.width,
      c.height, ms);
  return 1;
}
