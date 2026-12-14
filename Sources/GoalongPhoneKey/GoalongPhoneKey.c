#include "GoalongPhoneKey.h"

// The macOS 15 file keychain can return a raw private key even when
// SecKeyCreateRandomKey reports kSecAttrIsExtractable=false. This legacy
// Security API lets us request SENSITIVE at generation as well. Never allow
// EXTRACTABLE on the private key, even for wrapped exports.
OSStatus GoalongCreatePhoneKeyPair(SecKeychainRef keychain, CFDataRef tag,
                                   SecKeyRef *publicKey, SecKeyRef *privateKey) {
    *publicKey = NULL;
    *privateKey = NULL;
    CFIndex length = CFDataGetLength(tag);
    if (length <= 0 || length > UINT32_MAX) return errSecParam;

    SecKeyRef pub = NULL, priv = NULL;
    OSStatus status = SecKeyCreatePair(keychain, CSSM_ALGID_ECDSA, 256, 0,
                                       CSSM_KEYUSE_VERIFY, CSSM_KEYATTR_EXTRACTABLE,
                                       CSSM_KEYUSE_SIGN, CSSM_KEYATTR_PERMANENT | CSSM_KEYATTR_SENSITIVE,
                                       NULL, &pub, &priv);
    if (status == errSecSuccess && (!pub || !priv)) status = errSecInternalComponent;
    if (status == errSecSuccess) {
        // The application tag is the UTF-8 label scoped to this build channel.
        // Leave the public key hash untouched so SecIdentity can find the pair.
        void *bytes = (void *)CFDataGetBytePtr(tag);
        SecKeychainAttribute fields[] = {
            { kSecKeyPrintName, (UInt32)length, bytes },
            { kSecKeyApplicationTag, (UInt32)length, bytes }
        };
        SecKeychainAttributeList attributes = { 2, fields };
        status = SecKeychainItemModifyAttributesAndData((SecKeychainItemRef)priv, &attributes, 0, NULL);
    }
    if (status != errSecSuccess) {
        if (priv) {
            SecKeychainItemDelete((SecKeychainItemRef)priv);
            CFRelease(priv);
        }
        if (pub) CFRelease(pub);
        return status;
    }
    *publicKey = pub;
    *privateKey = priv;
    return errSecSuccess;
}
