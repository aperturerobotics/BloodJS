/* Reusable BloodJS Wasm reactor bridge (`bloodjs-rt-core.wasm`).
 * Imports per-module hooks from Wasm module "aot" and WASI clock/random from
 * "wasi_snapshot_preview1". Compiled once; never rebuilt per mod. */
#include <stdint.h>

static uint32_t g_aot_ptrs[96];
static uint64_t g_box_key[17];

uint64_t bloodjs_reactor_get(void) { return g_box_key[0]; }
void bloodjs_reactor_set(uint64_t h) { g_box_key[0] = h; }
uint32_t bloodjs_bytes_addr(const uint8_t *p) { return (uint32_t)(uintptr_t)p; }
uint32_t bloodjs_u32s_addr(const uint32_t *p) { return (uint32_t)(uintptr_t)p; }
uint32_t bloodjs_u64s_addr(const uint64_t *p) { return (uint32_t)(uintptr_t)p; }
uint32_t bloodjs_aot_ptrs_addr(void) { return (uint32_t)(uintptr_t)g_aot_ptrs; }
void bloodjs_set_aot_ptr(uint32_t idx, uint32_t val) { if (idx < 96u) g_aot_ptrs[idx] = val; }
uint64_t bloodjs_box_key_addr(void) { return (uint64_t)(uintptr_t)g_box_key; }

#define BLOODJS_MAX_IMPORTS 64
#define BLOODJS_MAX_IMPORT_NAME 64

static uint8_t g_imp_names[BLOODJS_MAX_IMPORTS][BLOODJS_MAX_IMPORT_NAME];
static uint32_t g_imp_lens[BLOODJS_MAX_IMPORTS];
static uint32_t g_imp_count = 0;

void bloodjs_register_import(uint32_t idx, const uint8_t *name, uint32_t len) {
    if (idx >= BLOODJS_MAX_IMPORTS) return;
    if (len > BLOODJS_MAX_IMPORT_NAME) len = BLOODJS_MAX_IMPORT_NAME;
    for (uint32_t i = 0; i < len; i++) g_imp_names[idx][i] = name[i];
    g_imp_lens[idx] = len;
    if (idx + 1u > g_imp_count) g_imp_count = idx + 1u;
}

#ifdef __wasm__
__attribute__((import_module("wasi_snapshot_preview1"), import_name("clock_time_get")))
extern uint32_t __wasi_clock_time_get(uint32_t id, uint64_t precision, uint64_t *time);
__attribute__((import_module("wasi_snapshot_preview1"), import_name("random_get")))
extern uint32_t __wasi_random_get(uint8_t *buf, uint32_t len);

__attribute__((import_module("aot"), import_name("bytecode_len")))
extern uint32_t __aot_bytecode_len(void);
__attribute__((import_module("aot"), import_name("bytecode_copy")))
extern void __aot_bytecode_copy(uint8_t *dst, uint32_t len);
__attribute__((import_module("aot"), import_name("meta_len")))
extern uint32_t __aot_meta_len(void);
__attribute__((import_module("aot"), import_name("meta_copy")))
extern void __aot_meta_copy(uint8_t *dst, uint32_t len);
__attribute__((import_module("aot"), import_name("host_call")))
extern uint32_t __aot_host_call(uint32_t idx, uint8_t *data, uint32_t len);
__attribute__((import_module("aot"), import_name("call_aot")))
extern double __aot_call_aot(uint32_t slot, uint32_t argc, double a0, double a1, double a2, double a3);
__attribute__((import_module("aot"), import_name("call_aot_bytes")))
extern double __aot_call_aot_bytes(uint32_t slot, uint8_t *buf, uint32_t len, uint32_t argc, double a0, double a1);
__attribute__((import_module("aot"), import_name("call_aot_f64s")))
extern double __aot_call_aot_f64s(uint32_t slot, const double *args, uint32_t count);
__attribute__((import_module("aot"), import_name("set_aot_roots_base")))
extern void __aot_set_aot_roots_base(uint32_t roots_addr, uint32_t ptrs_addr, uint32_t stress);
__attribute__((import_module("aot"), import_name("call_aot_proto")))
extern uint64_t __aot_call_aot_proto(uint32_t slot, uint64_t this_w, uint32_t crow, uint32_t args_slot, uint32_t argc);

double bloodjs_now_ms(void) {
    uint64_t ns = 0;
    if (__wasi_clock_time_get(0u, 1000000ULL, &ns) != 0u) return 0.0;
    return (double)(ns / 1000000ULL);
}
uint32_t bloodjs_random_bytes(uint8_t *buf, uint32_t len) {
    return __wasi_random_get(buf, len) == 0u ? 1u : 0u;
}
uint32_t bloodjs_bytecode_len(void) { return __aot_bytecode_len(); }
void bloodjs_bytecode_copy(uint8_t *dst, uint32_t len) { __aot_bytecode_copy(dst, len); }
uint32_t bloodjs_meta_len(void) { return __aot_meta_len(); }
void bloodjs_meta_copy(uint8_t *dst, uint32_t len) { __aot_meta_copy(dst, len); }
double bloodjs_call_aot(uint32_t slot, uint32_t argc, double a0, double a1, double a2, double a3) {
    return __aot_call_aot(slot, argc, a0, a1, a2, a3);
}
double bloodjs_call_aot_bytes(uint32_t slot, uint8_t *buf, uint32_t len, uint32_t argc, double a0, double a1) {
    return __aot_call_aot_bytes(slot, buf, len, argc, a0, a1);
}
double bloodjs_call_aot_f64s(uint32_t slot, const double *args, uint32_t count) {
    return __aot_call_aot_f64s(slot, args, count);
}
void bloodjs_set_aot_roots_base(uint32_t roots_addr, uint32_t ptrs_addr, uint32_t stress) {
    __aot_set_aot_roots_base(roots_addr, ptrs_addr, stress);
}
uint64_t bloodjs_call_aot_proto(uint32_t slot, uint64_t this_w, uint32_t crow, uint32_t args_slot, uint32_t argc) {
    return __aot_call_aot_proto(slot, this_w, crow, args_slot, argc);
}
uint32_t bloodjs_host_call_named(const uint8_t *name, uint32_t name_len, uint8_t *data, uint32_t data_len) {
    for (uint32_t i = 0; i < g_imp_count; i++) {
        if (g_imp_lens[i] != name_len) continue;
        uint32_t eq = 1;
        for (uint32_t j = 0; j < name_len; j++) {
            if (g_imp_names[i][j] != name[j]) { eq = 0; break; }
        }
        if (eq) return __aot_host_call(i, data, data_len);
    }
    return 0u;
}
#else
double bloodjs_now_ms(void) { return 0.0; }
uint32_t bloodjs_random_bytes(uint8_t *buf, uint32_t len) { (void)buf; (void)len; return 0u; }
uint32_t bloodjs_bytecode_len(void) { return 0u; }
void bloodjs_bytecode_copy(uint8_t *dst, uint32_t len) { (void)dst; (void)len; }
uint32_t bloodjs_meta_len(void) { return 0u; }
void bloodjs_meta_copy(uint8_t *dst, uint32_t len) { (void)dst; (void)len; }
double bloodjs_call_aot(uint32_t slot, uint32_t argc, double a0, double a1, double a2, double a3) {
    (void)slot; (void)argc; (void)a0; (void)a1; (void)a2; (void)a3; return 0.0;
}
double bloodjs_call_aot_bytes(uint32_t slot, uint8_t *buf, uint32_t len, uint32_t argc, double a0, double a1) {
    (void)slot; (void)buf; (void)len; (void)argc; (void)a0; (void)a1; return 0.0;
}
double bloodjs_call_aot_f64s(uint32_t slot, const double *args, uint32_t count) {
    (void)slot; (void)args; (void)count; return 0.0;
}
void bloodjs_set_aot_roots_base(uint32_t roots_addr, uint32_t ptrs_addr, uint32_t stress) {
    (void)roots_addr; (void)ptrs_addr; (void)stress;
}
uint64_t bloodjs_call_aot_proto(uint32_t slot, uint64_t this_w, uint32_t crow, uint32_t args_slot, uint32_t argc) {
    (void)slot; (void)this_w; (void)crow; (void)args_slot; (void)argc; return 0xFFF9000000000000ULL;
}
uint32_t bloodjs_host_call_named(const uint8_t *name, uint32_t name_len, uint8_t *data, uint32_t data_len) {
    (void)name; (void)name_len; (void)data; (void)data_len; return 0u;
}
#endif
