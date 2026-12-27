/* Independent compiler qualification: exact authenticated-null schema required by stock XNU.
 * This is a compile-only semantic probe, not an authentication bypass or production patch.
 */
#if !__has_feature(ptrauth_intrinsics)
#error pointer authentication intrinsics absent
#endif
#include <ptrauth.h>
struct Slot4 {
  void * __ptrauth(ptrauth_key_process_independent_data, 1, ptrauth_string_discriminator("qualification.slot"), "authenticates-null-values") value;
};
__attribute__((noinline,used)) void qual4_store_null(struct Slot4 *slot) { slot->value = (void *)0; }
__attribute__((noinline,used)) void qual4_store_value(struct Slot4 *slot, void *value) { slot->value = value; }
__attribute__((noinline,used)) void *qual4_load(struct Slot4 *slot) { return slot->value; }
