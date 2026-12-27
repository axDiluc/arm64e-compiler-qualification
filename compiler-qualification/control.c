/* Independent compiler qualification control: ordinary schema, not a kernel source modification. */
#if !__has_feature(ptrauth_intrinsics)
#error pointer authentication intrinsics absent
#endif
#include <ptrauth.h>
struct Slot3 {
  void * __ptrauth(ptrauth_key_process_independent_data, 1, ptrauth_string_discriminator("qualification.slot")) value;
};
__attribute__((noinline,used)) void qual3_store_null(struct Slot3 *slot) { slot->value = (void *)0; }
__attribute__((noinline,used)) void qual3_store_value(struct Slot3 *slot, void *value) { slot->value = value; }
__attribute__((noinline,used)) void *qual3_load(struct Slot3 *slot) { return slot->value; }
