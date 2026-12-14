#pragma once
#include <Security/Security.h>

// Generate a signing-only P-256 key in the supplied file keychain (nil: the default).
// The caller receives references only. The public key is transient.
OSStatus GoalongCreatePhoneKeyPair(SecKeychainRef _Nullable keychain,
                                   CFDataRef _Nonnull tag,
                                   SecKeyRef _Nullable * _Nonnull CF_RETURNS_RETAINED publicKey,
                                   SecKeyRef _Nullable * _Nonnull CF_RETURNS_RETAINED privateKey);
