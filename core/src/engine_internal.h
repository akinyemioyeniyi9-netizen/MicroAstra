// Engine-internal definitions shared by the core translation units. Not part of the C ABI.
#ifndef MICROASTRA_ENGINE_INTERNAL_H
#define MICROASTRA_ENGINE_INTERNAL_H
#include <atomic>

#include "microastra.h"

struct ma_context {
    std::atomic<bool> cancelled{false};
};

namespace microastra {
inline bool cancelled(const ma_context *ctx) {
    return ctx->cancelled.load();
}
}  // namespace microastra
#endif
