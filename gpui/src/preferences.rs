use std::collections::{HashMap, HashSet};
use std::fs;
use std::io::{self, ErrorKind, Write};
use std::path::{Path, PathBuf};

use recount::model::{Dataset, NameSource};
use recount::stats::Scope;
use serde::{Deserialize, Serialize};

#[derive(Clone, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Preferences {
    #[serde(rename = "excludedPeople")]
    pub people: HashSet<String>,
    #[serde(rename = "excludedConversations")]
    pub groups: HashSet<String>,
    #[serde(rename = "localLabels")]
    pub labels: HashMap<String, String>,
    #[serde(rename = "localGroupLabels")]
    pub group_labels: HashMap<String, String>,
}

pub struct PreferenceFile {
    path: PathBuf,
    legacy: PathBuf,
}

impl PreferenceFile {
    pub fn new(home: &Path) -> Self {
        Self {
            path: home.join("Library/Application Support/Recount GPUI/preferences.json"),
            legacy: home.join("Library/Preferences/dev.recount.app.plist"),
        }
    }

    pub fn load(&self) -> io::Result<Preferences> {
        match fs::read(&self.path) {
            Ok(bytes) => Ok(serde_json::from_slice(&bytes)?),
            Err(err) if err.kind() == ErrorKind::NotFound => match fs::File::open(&self.legacy) {
                Ok(file) => plist::from_reader(file).map_err(io::Error::other),
                Err(err) if err.kind() == ErrorKind::NotFound => Ok(Preferences::default()),
                Err(err) => Err(err),
            },
            Err(err) => Err(err),
        }
    }

    pub fn save(&self, prefs: &Preferences) -> io::Result<()> {
        let dir = self.path.parent().unwrap();
        fs::create_dir_all(dir)?;
        let mut file = tempfile::NamedTempFile::new_in(dir)?;
        serde_json::to_writer(&mut file, prefs)?;
        file.flush()?;
        file.persist(&self.path)?;
        Ok(())
    }
}

impl Preferences {
    pub fn is_excluded(&self, scope: &Scope) -> bool {
        match scope {
            Scope::Person(id) => self.people.contains(id),
            Scope::Group(id) => self.groups.contains(id),
            Scope::All => false,
        }
    }

    pub fn toggle(&mut self, scope: &Scope) {
        let (set, id) = match scope {
            Scope::Person(id) => (&mut self.people, id),
            Scope::Group(id) => (&mut self.groups, id),
            Scope::All => return,
        };
        if !set.remove(id) {
            set.insert(id.clone());
        }
    }

    pub fn label(&self, scope: &Scope) -> Option<&String> {
        match scope {
            Scope::Person(id) => self.labels.get(id),
            Scope::Group(id) => self.group_labels.get(id),
            Scope::All => None,
        }
    }

    pub fn set_label(&mut self, scope: &Scope, value: &str) {
        let (labels, id) = match scope {
            Scope::Person(id) => (&mut self.labels, id),
            Scope::Group(id) => (&mut self.group_labels, id),
            Scope::All => return,
        };
        let value = value.trim();
        if value.is_empty() {
            labels.remove(id);
        } else {
            labels.insert(id.clone(), value.into());
        }
    }
}

pub struct SourceNames {
    people: HashMap<String, String>,
    groups: HashMap<String, String>,
}

impl SourceNames {
    pub fn capture(data: &Dataset) -> Self {
        Self {
            people: data
                .people
                .iter()
                .filter_map(|p| Some((p.id.clone(), p.display_name.clone()?)))
                .collect(),
            groups: data
                .conversations
                .iter()
                .filter(|g| g.is_group && g.name_source == NameSource::Explicit)
                .map(|g| (g.id.clone(), g.name.clone()))
                .collect(),
        }
    }

    pub fn apply(
        &self,
        data: &mut Dataset,
        prefs: &Preferences,
        contacts: &HashMap<String, String>,
    ) {
        for p in &mut data.people {
            p.display_name = prefs
                .labels
                .get(&p.id)
                .or(contacts.get(&p.address))
                .or(self.people.get(&p.id))
                .cloned();
        }
        let names: HashMap<_, _> = data
            .people
            .iter()
            .map(|p| (p.id.as_str(), p.name()))
            .collect();
        for g in data.conversations.iter_mut().filter(|g| g.is_group) {
            g.name = if let Some(name) = prefs.group_labels.get(&g.id).or(self.groups.get(&g.id)) {
                name.clone()
            } else {
                let members: Vec<_> = g
                    .participant_ids
                    .iter()
                    .filter_map(|id| names.get(id.as_str()).copied())
                    .collect();
                if members.is_empty() {
                    "Unnamed group".into()
                } else {
                    members.join(", ")
                }
            };
        }
    }
}
