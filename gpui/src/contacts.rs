use std::{
    collections::{BTreeSet, HashMap, HashSet},
    ffi::{CStr, CString, c_char, c_void},
    ptr::NonNull,
    sync::{Arc, atomic::AtomicBool},
};

use crate::importer::check_cancelled;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Access {
    NotDetermined,
    Authorized,
    Denied,
    Restricted,
}

#[derive(Default, Clone)]
pub struct Resolution {
    pub names: HashMap<String, String>,
    pub thumbnails: HashMap<String, Vec<u8>>,
    pub unmatched_count: usize,
    pub ambiguous_count: usize,
}

impl Resolution {
    pub fn matched_count(&self) -> usize {
        self.names.len()
            + self
                .thumbnails
                .keys()
                .filter(|key| !self.names.contains_key(*key))
                .count()
    }
}

#[derive(Clone, Hash, PartialEq, Eq, Debug)]
enum Query {
    Email(String),
    Phone(String),
}

impl Query {
    fn parse(address: &str) -> Option<Self> {
        let address = address.trim();
        let address = ["mailto:", "tel:"]
            .iter()
            .find_map(|prefix| {
                address
                    .get(..prefix.len())
                    .filter(|s| s.eq_ignore_ascii_case(prefix))
                    .map(|_| address[prefix.len()..].trim())
            })
            .unwrap_or(address);
        if address.contains('@') {
            let (local, domain) = address.split_once('@')?;
            if local.is_empty()
                || domain.is_empty()
                || domain.contains('@')
                || address.contains([':', '\0'])
                || address.chars().any(char::is_whitespace)
            {
                return None;
            }
            Some(Self::Email(address.to_lowercase()))
        } else if address.chars().any(|c| c.is_ascii_digit())
            && address
                .chars()
                .all(|c| c.is_ascii_digit() || "+()-.".contains(c) || c.is_whitespace())
            && !address.chars().skip(1).any(|c| c == '+')
        {
            Some(Self::Phone(address.to_owned()))
        } else {
            None
        }
    }
}

struct Candidate {
    identifier: String,
    name: Option<String>,
    thumbnail: Option<Vec<u8>>,
}

enum Match {
    Unique {
        name: Option<String>,
        thumbnail: Option<Vec<u8>>,
    },
    Ambiguous,
    Missing,
}

fn classify(candidates: Vec<Candidate>) -> Match {
    if candidates
        .iter()
        .map(|c| &c.identifier)
        .collect::<HashSet<_>>()
        .len()
        > 1
    {
        return Match::Ambiguous;
    }
    let name = candidates
        .iter()
        .filter_map(|c| c.name.as_deref())
        .map(str::trim)
        .find(|name| !name.is_empty())
        .map(str::to_owned);
    let thumbnail = candidates
        .into_iter()
        .filter_map(|c| c.thumbnail)
        .find(|image| !image.is_empty());
    if name.is_none() && thumbnail.is_none() {
        Match::Missing
    } else {
        Match::Unique { name, thumbnail }
    }
}

fn matching(
    addresses: &[String],
    cancel: &AtomicBool,
    mut fetch: impl FnMut(&Query) -> Result<Vec<Candidate>, String>,
) -> Result<Resolution, String> {
    let mut result = Resolution::default();
    let mut cache = HashMap::new();
    for address in addresses.iter().collect::<BTreeSet<_>>() {
        check_cancelled(cancel)?;
        let Some(query) = Query::parse(address) else {
            result.unmatched_count += 1;
            continue;
        };
        let found = match cache.entry(query) {
            std::collections::hash_map::Entry::Occupied(entry) => entry.into_mut(),
            std::collections::hash_map::Entry::Vacant(entry) => {
                let candidates = fetch(entry.key())?;
                entry.insert(classify(candidates))
            }
        };
        match found {
            Match::Unique { name, thumbnail } => {
                if let Some(name) = name {
                    result.names.insert(address.clone(), name.clone());
                }
                if let Some(thumbnail) = thumbnail {
                    result.thumbnails.insert(address.clone(), thumbnail.clone());
                }
            }
            Match::Ambiguous => result.ambiguous_count += 1,
            Match::Missing => result.unmatched_count += 1,
        }
    }
    Ok(result)
}

unsafe extern "C" {
    fn recount_contacts_access() -> i32;
    fn recount_contacts_open(request_access: bool) -> *mut c_void;
    fn recount_contacts_close(store: *mut c_void);
    fn recount_contacts_find(
        store: *mut c_void,
        query: *const c_char,
        email: bool,
        receive: unsafe extern "C" fn(*mut c_void, *const c_char, *const c_char, *const u8, usize),
        context: *mut c_void,
    ) -> bool;
}

pub fn access() -> Access {
    match unsafe { recount_contacts_access() } {
        0 => Access::NotDetermined,
        1 => Access::Authorized,
        2 => Access::Denied,
        _ => Access::Restricted,
    }
}

pub fn is_authorized() -> bool {
    access() == Access::Authorized
}

struct Store(NonNull<c_void>);

impl Drop for Store {
    fn drop(&mut self) {
        unsafe { recount_contacts_close(self.0.as_ptr()) };
    }
}

unsafe extern "C" fn receive(
    context: *mut c_void,
    identifier: *const c_char,
    name: *const c_char,
    photo: *const u8,
    size: usize,
) {
    // Contacts calls this synchronously. All borrowed Cocoa buffers expire after it returns.
    let candidates = unsafe { &mut *context.cast::<Vec<Candidate>>() };
    let identifier = unsafe { CStr::from_ptr(identifier) }
        .to_string_lossy()
        .into_owned();
    let name = (!name.is_null()).then(|| {
        unsafe { CStr::from_ptr(name) }
            .to_string_lossy()
            .into_owned()
    });
    let thumbnail = (!photo.is_null() && size != 0)
        .then(|| unsafe { std::slice::from_raw_parts(photo, size) }.to_vec());
    candidates.push(Candidate {
        identifier,
        name,
        thumbnail,
    });
}

/// Call on a background thread. An explicit access request waits for macOS's decision.
pub fn resolve(
    addresses: &[String],
    request_access: bool,
    cancel: &Arc<AtomicBool>,
) -> Result<Resolution, String> {
    check_cancelled(cancel)?;
    let store = NonNull::new(unsafe { recount_contacts_open(request_access) })
        .map(Store)
        .ok_or_else(|| "Allow Contacts in System Settings to load names and photos.".to_owned())?;
    matching(addresses, cancel, |query| {
        let (value, email) = match query {
            Query::Email(value) => (value, true),
            Query::Phone(value) => (value, false),
        };
        let value = CString::new(value.as_bytes()).map_err(|_| "Invalid Contacts address.")?;
        let mut candidates = Vec::new();
        let found = unsafe {
            recount_contacts_find(
                store.0.as_ptr(),
                value.as_ptr(),
                email,
                receive,
                (&mut candidates as *mut Vec<Candidate>).cast(),
            )
        };
        found.then_some(candidates).ok_or_else(|| {
            "Couldn’t load contact names and photos. Check Contacts access in System Settings."
                .to_owned()
        })
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn matching_uses_native_phone_forms_and_normalized_emails() {
        let addresses = [
            "  TEL:+1 (415) 555-0101 ",
            "(415) 555-0101",
            "+44 20 1234 5678",
            "MAILTO:Example@Test.com",
            "example@test.com",
            "example@test.com",
            "Unknown sender (42)",
            "12+34",
            "@example.com",
            "bad @example.com",
        ]
        .map(str::to_owned);
        let mut queries = Vec::new();
        let result = matching(&addresses, &AtomicBool::default(), |query| {
            queries.push(query.clone());
            let id = "unified".to_owned();
            Ok(vec![
                Candidate {
                    identifier: id.clone(),
                    name: Some(" Person ".into()),
                    thumbnail: None,
                },
                Candidate {
                    identifier: id,
                    name: None,
                    thumbnail: Some(vec![1, 2]),
                },
            ])
        })
        .unwrap();
        assert_eq!(queries.len(), 4);
        for phone in ["+1 (415) 555-0101", "(415) 555-0101", "+44 20 1234 5678"] {
            assert!(queries.contains(&Query::Phone(phone.into())));
        }
        assert_eq!(result.matched_count(), 5);
        assert_eq!(result.names[&addresses[0]], "Person");
        assert_eq!(result.thumbnails[&addresses[3]], [1, 2]);
        assert_eq!(result.unmatched_count, 4);
    }

    #[test]
    fn distinguishes_photo_only_matches_missing_fields_and_ambiguous_cards() {
        let addresses = [
            "same@example.com",
            "photo@example.com",
            "ambiguous@example.com",
            "blank@example.com",
        ]
        .map(str::to_owned);
        let result = matching(&addresses, &AtomicBool::default(), |query| {
            let Query::Email(email) = query else {
                panic!("expected email")
            };
            let candidate = |key: &str, name: &str, photo: &[u8]| Candidate {
                identifier: key.into(),
                name: Some(name.into()),
                thumbnail: Some(photo.to_vec()),
            };
            Ok(match email.as_str() {
                "same@example.com" => vec![candidate("1", "Alex", &[])],
                "photo@example.com" => vec![candidate("1", " ", &[1, 2])],
                "ambiguous@example.com" => {
                    vec![candidate("1", "Alex", &[1]), candidate("2", "Alex", &[2])]
                }
                _ => vec![candidate("1", "\t", &[])],
            })
        })
        .unwrap();
        assert_eq!(result.matched_count(), 2);
        assert_eq!(result.unmatched_count, 1);
        assert_eq!(result.ambiguous_count, 1);
        assert_eq!(
            result.names,
            HashMap::from([(addresses[0].clone(), "Alex".into())])
        );
        assert_eq!(
            result.thumbnails,
            HashMap::from([(addresses[1].clone(), vec![1, 2])])
        );
        assert!(
            matching(&addresses, &AtomicBool::new(true), |_| panic!(
                "cancelled lookup ran"
            ))
            .is_err()
        );
        assert!(
            matching(&addresses, &AtomicBool::default(), |_| Err(
                "read error".into()
            ))
            .is_err()
        );
    }
}
