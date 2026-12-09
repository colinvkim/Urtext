#import <Contacts/Contacts.h>
#import <Foundation/Foundation.h>

int recount_contacts_access(void) {
    switch ([CNContactStore authorizationStatusForEntityType:CNEntityTypeContacts]) {
        case CNAuthorizationStatusNotDetermined: return 0;
        case CNAuthorizationStatusAuthorized: return 1;
        case CNAuthorizationStatusDenied: return 2;
        default: return 3;
    }
}

void *recount_contacts_open(bool request_access) {
    @autoreleasepool {
        CNContactStore *store = [[CNContactStore alloc] init];
        if (recount_contacts_access() != 1) {
            if (!request_access || recount_contacts_access() != 0) return NULL;
            dispatch_semaphore_t done = dispatch_semaphore_create(0);
            __block BOOL allowed = NO;
            [store requestAccessForEntityType:CNEntityTypeContacts
                            completionHandler:^(BOOL granted, NSError *error) {
                allowed = granted && !error;
                dispatch_semaphore_signal(done);
            }];
            dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
            if (!allowed) return NULL;
        }
        return (__bridge_retained void *)store;
    }
}

void recount_contacts_close(void *store) {
    CFBridgingRelease(store);
}

typedef void (*CandidateReceiver)(void *, const char *, const char *, const void *, size_t);

bool recount_contacts_find(void *store_ptr, const char *query, bool email,
                           CandidateReceiver receive, void *context) {
    @autoreleasepool {
        CNContactStore *store = (__bridge CNContactStore *)store_ptr;
        NSString *value = [NSString stringWithUTF8String:query];
        NSPredicate *predicate = email
            ? [CNContact predicateForContactsMatchingEmailAddress:value]
            : [CNContact predicateForContactsMatchingPhoneNumber:
                         [CNPhoneNumber phoneNumberWithStringValue:value]];
        NSArray *keys = @[CNContactIdentifierKey, CNContactPhoneNumbersKey,
                          CNContactEmailAddressesKey, CNContactThumbnailImageDataKey,
                          [CNContactFormatter descriptorForRequiredKeysForStyle:CNContactFormatterStyleFullName]];
        NSError *error = nil;
        NSArray<CNContact *> *contacts = [store unifiedContactsMatchingPredicate:predicate
                                                                      keysToFetch:keys error:&error];
        if (error || !contacts) return false;
        for (CNContact *contact in contacts) {
            NSString *name = [CNContactFormatter stringFromContact:contact style:CNContactFormatterStyleFullName];
            NSData *photo = contact.thumbnailImageData;
            receive(context, contact.identifier.UTF8String, name.UTF8String, photo.bytes, photo.length);
        }
        return true;
    }
}
