use std::collections::{HashMap, HashSet};
use std::path::PathBuf;
use std::rc::Rc;
use std::sync::{
    Arc,
    atomic::{AtomicBool, Ordering},
};

use chrono::{Months, NaiveDate};
use gpui::{prelude::*, *};
use gpui_component::{
    date_picker::{DatePickerEvent, DatePickerState},
    input::{InputEvent, InputState},
};
use recount::{
    contacts::{self, Access},
    demo, importer,
    model::{Dataset, calendar},
    stats::{DatePreset, DateRange, Engine, GroupStatistics, PersonStatistics, Report, Scope},
    words::{self, WordCount},
};

use crate::lists::Browser;
use crate::preferences::{PreferenceFile, Preferences, SourceNames};
use crate::reports::{ReportEvent, ReportView};

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Section {
    Overview,
    People,
    Groups,
}
impl Section {
    pub fn title(self) -> &'static str {
        match self {
            Self::Overview => "Overview",
            Self::People => "People",
            Self::Groups => "Groups",
        }
    }
}

#[derive(Clone, PartialEq, Eq)]
pub enum Source {
    Sample,
    Database(PathBuf),
}
impl Source {
    pub fn name(&self) -> String {
        match self {
            Self::Sample => "Sample data".into(),
            Self::Database(path) if *path == local_database() => "Messages on this Mac".into(),
            Self::Database(path) => path
                .file_name()
                .unwrap_or_default()
                .to_string_lossy()
                .into_owned(),
        }
    }
}
pub fn local_database() -> PathBuf {
    std::env::home_dir()
        .unwrap_or_default()
        .join("Library/Messages/chat.db")
}

pub struct Library {
    pub data: Arc<Dataset>,
    pub source: Source,
    names: SourceNames,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Panel {
    Import,
    Settings,
    Notes,
    Label,
    Dates,
    Forget,
}

pub struct Job(Arc<AtomicBool>);
impl Job {
    fn start(slot: &mut Option<Self>) -> Arc<AtomicBool> {
        let flag = Arc::new(AtomicBool::new(false));
        *slot = Some(Self(flag.clone()));
        flag
    }
}
impl Drop for Job {
    fn drop(&mut self) {
        self.0.store(true, Ordering::Release);
    }
}

pub struct Recount {
    pub focus: FocusHandle,
    pub library: Option<Library>,
    pub section: Section,
    pub people_browser: Browser,
    pub group_browser: Browser,
    pub panel: Option<Panel>,
    pub preset: DatePreset,
    pub custom: (NaiveDate, NaiveDate),
    pub dates: [Entity<DatePickerState>; 2],
    pub timezone: String,
    pub range: Option<DateRange>,
    pub prefs: Preferences,
    preference_file: PreferenceFile,
    pub people: Arc<Vec<PersonStatistics>>,
    pub groups: Vec<GroupStatistics>,
    engine: Option<Arc<Engine>>,
    pub views: HashMap<Scope, Entity<ReportView>>,
    valid_reports: HashSet<Scope>,
    pending_reports: HashSet<Scope>,
    pub scrolls: HashMap<Scope, ScrollHandle>,
    revision: u64,
    pub calculation: Option<Job>,
    pub importing: Option<Job>,
    pub resolving: Option<Job>,
    pub access: Access,
    pub contact_feedback: Option<String>,
    pub contact_prompt_dismissed: bool,
    pub notes_dismissed: bool,
    contact_names: HashMap<String, String>,
    pub photos: Rc<HashMap<String, ImageSource>>,
    pub undo: Option<(Scope, String)>,
    pub error: Option<String>,
    pub import_copy: bool,
    pub analyze_emojis: bool,
    pub definitions: bool,
    pub label_input: Entity<InputState>,
    pub searching: Option<Job>,
    pub word_result: Option<Result<WordCount, String>>,
}

impl Recount {
    pub fn new(sample: bool, window: &mut Window, cx: &mut Context<Self>) -> Self {
        let today = calendar().now().date_naive();
        let custom = (today - Months::new(1), today);
        let home = std::env::home_dir().expect("macOS user home");
        let preference_file = PreferenceFile::new(&home);
        let (prefs, error) = if sample {
            (Preferences::default(), None)
        } else {
            match preference_file.load() {
                Ok(p) => (p, None),
                Err(err) => (
                    Preferences::default(),
                    Some(format!("Could not read Recount preferences. {err}")),
                ),
            }
        };
        let focus = cx.focus_handle();
        focus.focus(window, cx);
        let mut app = Self {
            focus,
            library: None,
            section: Section::Overview,
            panel: None,
            people_browser: Browser::new(Section::People, window, cx),
            group_browser: Browser::new(Section::Groups, window, cx),
            preset: DatePreset::ThisYear,
            custom,
            timezone: calendar().name().to_owned(),
            dates: std::array::from_fn(|_| cx.new(|cx| DatePickerState::new(window, cx))),
            range: None,
            prefs,
            preference_file,
            people: Arc::default(),
            groups: Vec::new(),
            engine: None,
            views: HashMap::new(),
            valid_reports: HashSet::new(),
            pending_reports: HashSet::new(),
            scrolls: HashMap::new(),
            revision: 0,
            calculation: None,
            importing: None,
            resolving: None,
            access: Access::NotDetermined,
            contact_feedback: None,
            contact_prompt_dismissed: false,
            notes_dismissed: false,
            contact_names: HashMap::new(),
            photos: Rc::default(),
            undo: None,
            error,
            import_copy: false,
            analyze_emojis: false,
            definitions: false,
            label_input: cx.new(|cx| InputState::new(window, cx).placeholder("Local label")),
            searching: None,
            word_result: None,
        };
        for picker in &app.dates {
            cx.subscribe(picker, |_, _, _: &DatePickerEvent, cx| cx.notify())
                .detach();
        }
        cx.subscribe_in(&app.label_input, window, |this, _, event, window, cx| {
            if matches!(event, InputEvent::PressEnter { .. }) && this.panel == Some(Panel::Label) {
                this.save_label(window, cx);
            }
        })
        .detach();
        cx.observe_window_activation(window, |this, window, cx| {
            if window.is_window_active() {
                this.check_access(window, cx);
            }
        })
        .detach();
        if sample {
            app.start_import(Source::Sample, false, window, cx);
        }
        app
    }

    pub fn sample(&self) -> bool {
        self.library
            .as_ref()
            .is_some_and(|l| l.source == Source::Sample)
    }
    pub fn real(&self) -> bool {
        self.library.is_some() && !self.sample()
    }
    pub fn scope(&self) -> Scope {
        match self.section {
            Section::People => self.people_browser.detail.clone().map(Scope::Person),
            Section::Groups => self.group_browser.detail.clone().map(Scope::Group),
            Section::Overview => None,
        }
        .unwrap_or(Scope::All)
    }

    pub fn scope_name(&self, scope: &Scope) -> Option<String> {
        let data = &self.library.as_ref()?.data;
        match scope {
            Scope::Person(id) => data
                .people
                .iter()
                .find(|p| p.id == *id)
                .map(|p| p.name().into()),
            Scope::Group(id) => data
                .conversations
                .iter()
                .find(|g| g.is_group && g.id == *id)
                .map(|g| g.name.clone()),
            Scope::All => None,
        }
    }

    pub fn notes(&self) -> Vec<&str> {
        self.library
            .as_ref()
            .filter(|l| l.source != Source::Sample)
            .into_iter()
            .flat_map(|l| {
                l.data
                    .warnings
                    .iter()
                    .map(String::as_str)
                    .filter(|w| !w.starts_with("Only history available"))
            })
            .collect()
    }

    pub fn show_import(&mut self, cx: &mut Context<Self>) {
        if self.importing.is_none() {
            self.import_copy = false;
            self.analyze_emojis =
                self.real() && self.library.as_ref().unwrap().data.emoji_analysis_enabled;
            self.panel = Some(Panel::Import);
            self.error = None;
            cx.notify();
        }
    }

    pub fn choose_db(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let picker = cx.prompt_for_paths(PathPromptOptions {
            files: true,
            directories: false,
            multiple: false,
            prompt: Some("Import".into()),
        });
        cx.spawn_in(window, async move |this, cx| {
            let result = picker.await;
            let _ = this.update_in(cx, |app, window, cx| {
                if app.panel != Some(Panel::Import) {
                    return;
                }
                match result {
                    Ok(Ok(Some(paths))) => {
                        if let Some(path) = paths.into_iter().next() {
                            app.start_import(
                                Source::Database(path),
                                app.analyze_emojis,
                                window,
                                cx,
                            );
                        }
                    }
                    Ok(Err(err)) => {
                        app.error = Some(err.to_string());
                        cx.notify();
                    }
                    _ => {}
                }
            });
        })
        .detach();
    }

    pub fn start_import(
        &mut self,
        source: Source,
        emojis: bool,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        if self.importing.is_some() {
            return;
        }
        self.error = None;
        self.resolving = None;
        self.reset_word(true);
        let cancel = Job::start(&mut self.importing);
        let worker_source = source.clone();
        let worker_flag = cancel.clone();
        let task = cx.background_executor().spawn(async move {
            match worker_source {
                Source::Sample => Ok(demo::make(calendar().now())),
                Source::Database(path) => importer::load(&path, emojis, &worker_flag),
            }
        });
        cx.spawn_in(window, async move |this, cx| {
            let result = task.await;
            let _ = this.update_in(cx, |app, window, cx| {
                if cancel.load(Ordering::Acquire) {
                    return;
                }
                app.importing = None;
                match result {
                    Ok(data) => app.install(source, data, window, cx),
                    Err(err) => {
                        app.error = Some(err);
                        cx.notify();
                    }
                }
            });
        })
        .detach();
        cx.notify();
    }

    pub fn refresh_source(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if let Some(l) = &self.library {
            self.start_import(l.source.clone(), l.data.emoji_analysis_enabled, window, cx);
        } else {
            self.show_import(cx);
        }
    }

    fn install(
        &mut self,
        source: Source,
        mut data: Dataset,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let same =
            source != Source::Sample && self.library.as_ref().is_some_and(|l| l.source == source);
        self.contact_names.clear();
        self.clear_photos(cx);
        self.contact_feedback = None;
        self.undo = None;
        self.notes_dismissed = false;
        self.error = None;
        if !same {
            self.reset_word(true);
            self.people_browser.reset(window, cx);
            self.group_browser.reset(window, cx);
            self.section = Section::Overview;
            self.contact_prompt_dismissed = false;
            self.views.clear();
            self.scrolls.clear();
            if source == Source::Sample {
                self.preset = DatePreset::ThisYear;
                self.prefs = Preferences::default();
            } else {
                match self.preference_file.load() {
                    Ok(prefs) => self.prefs = prefs,
                    Err(err) => {
                        self.prefs = Preferences::default();
                        self.error = Some(format!("Could not read preferences. {err}"));
                    }
                }
            }
        } else {
            self.people_browser
                .reconcile(|id| data.people.iter().any(|p| p.id == id));
            self.group_browser
                .reconcile(|id| data.conversations.iter().any(|g| g.is_group && g.id == id));
        }
        let names = SourceNames::capture(&data);
        names.apply(&mut data, &self.prefs, &self.contact_names);
        self.library = Some(Library {
            data: Arc::new(data),
            source,
            names,
        });
        self.panel = None;
        self.engine = None;
        self.refresh_stats(window, cx);
        if self.real() {
            self.access = contacts::access();
            if self.access == Access::Authorized {
                self.resolve_contacts(false, window, cx);
            }
        }
        self.focus.focus(window, cx);
    }

    pub fn refresh_stats(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let Some(lib) = &self.library else { return };
        let data = lib.data.clone();
        let engine = self.engine.clone();
        let prefs = self.prefs.clone();
        let preset = self.preset;
        let custom = self.custom;
        self.reset_word(true);
        self.revision += 1;
        if engine.is_none() {
            self.views.clear();
            self.people = Arc::default();
            self.groups.clear();
            self.update_lists(cx);
        }
        self.valid_reports.clear();
        self.pending_reports.clear();
        let cancel = Job::start(&mut self.calculation);
        let worker_flag = cancel.clone();
        let task = cx.background_executor().spawn(async move {
            let range = preset.resolve(calendar().now().date_naive(), &data, custom);
            let engine =
                engine.unwrap_or_else(|| Arc::new(Engine::new(data, &prefs.people, &prefs.groups)));
            if worker_flag.load(Ordering::Acquire) {
                return None;
            }
            let report = Arc::new(engine.report(&Scope::All, &range));
            if worker_flag.load(Ordering::Acquire) {
                return None;
            }
            let people = Arc::new(engine.people(&range));
            let groups = engine.groups(&range);
            Some((range, engine, report, people, groups))
        });
        cx.spawn_in(window, async move |this, cx| {
            let Some((range, engine, report, people, groups)) = task.await else {
                return;
            };
            let _ = this.update_in(cx, |app, window, cx| {
                if cancel.load(Ordering::Acquire) {
                    return;
                }
                app.calculation = None;
                app.range = Some(range);
                app.engine = Some(engine);
                app.people = people;
                app.groups = groups;
                app.update_lists(cx);
                app.set_report(Scope::All, report, window, cx);
                app.ensure_detail(window, cx);
                app.resume_word(cx);
                cx.notify();
            });
        })
        .detach();
        cx.notify();
    }

    fn set_report(
        &mut self,
        scope: Scope,
        report: Arc<Report>,
        window: &Window,
        cx: &mut Context<Self>,
    ) {
        self.valid_reports.insert(scope.clone());
        let people = self.people.clone();
        let view = match self.views.entry(scope.clone()) {
            std::collections::hash_map::Entry::Occupied(entry) => {
                entry
                    .get()
                    .update(cx, |v, cx| v.set_data(scope, report, people, cx));
                entry.into_mut()
            }
            std::collections::hash_map::Entry::Vacant(entry) => {
                let view = cx.new(|cx| ReportView::new(scope, report, people, cx));
                cx.subscribe_in(&view, window, |app, _, event, window, cx| match event {
                    ReportEvent::People => {
                        app.people_browser.detail = None;
                        app.navigate(Section::People, window, cx);
                    }
                    ReportEvent::Person(id) => {
                        app.open_detail(Scope::Person(id.clone()), window, cx)
                    }
                    ReportEvent::Group(id) => app.open_detail(Scope::Group(id.clone()), window, cx),
                    ReportEvent::Import => app.show_import(cx),
                })
                .detach();
                entry.insert(view)
            }
        };
        view.update(cx, |v, cx| v.set_photos(self.photos.clone(), cx));
    }

    fn ensure_detail(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let scope = self.scope();
        if self.calculation.is_some()
            || scope == Scope::All
            || self.valid_reports.contains(&scope)
            || self.pending_reports.contains(&scope)
        {
            return;
        }
        let (Some(engine), Some(range)) = (self.engine.clone(), self.range) else {
            return;
        };
        self.pending_reports.insert(scope.clone());
        let revision = self.revision;
        let selected = scope.clone();
        let task = cx
            .background_executor()
            .spawn(async move { Arc::new(engine.report(&selected, &range)) });
        cx.spawn_in(window, async move |this, cx| {
            let report = task.await;
            let _ = this.update_in(cx, |app, window, cx| {
                if app.revision != revision {
                    return;
                }
                app.pending_reports.remove(&scope);
                app.set_report(scope, report, window, cx);
                cx.notify();
            });
        })
        .detach();
    }

    pub fn current_report(&self, scope: &Scope) -> Option<&Entity<ReportView>> {
        self.valid_reports
            .contains(scope)
            .then(|| self.views.get(scope))
            .flatten()
    }

    pub fn navigate(&mut self, section: Section, window: &mut Window, cx: &mut Context<Self>) {
        if self.library.is_none() || self.importing.is_some() && self.panel == Some(Panel::Import) {
            return;
        }
        let changed = self.section != section;
        if changed {
            self.reset_word(true);
        }
        self.panel = None;
        self.section = section;
        if changed {
            self.resume_word(cx);
        }
        self.focus.focus(window, cx);
        self.ensure_detail(window, cx);
        cx.notify();
    }

    pub fn open_detail(&mut self, scope: Scope, window: &mut Window, cx: &mut Context<Self>) {
        if self.scope() == scope || self.scope_name(&scope).is_none() {
            return;
        }
        self.reset_word(true);
        let (section, browser, id) = match scope {
            Scope::Person(id) => (Section::People, &mut self.people_browser, id),
            Scope::Group(id) => (Section::Groups, &mut self.group_browser, id),
            Scope::All => return,
        };
        if browser.detail.as_ref() != Some(&id) {
            browser.clear_word(window, cx);
        }
        browser.selected = Some(id.clone());
        browser.detail = Some(id);
        self.navigate(section, window, cx);
    }

    pub fn back(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.panel.is_some() {
            self.dismiss(window, cx);
            return;
        }
        match self.section {
            Section::Overview => return,
            Section::People => self.people_browser.detail = None,
            Section::Groups => self.group_browser.detail = None,
        }
        self.reset_word(true);
        self.browser_mut().clear_word(window, cx);
        self.focus.focus(window, cx);
        cx.notify();
    }

    pub fn dismiss(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.panel == Some(Panel::Import) {
            self.importing = None;
            self.error = None;
        }
        self.panel = match self.panel {
            Some(Panel::Forget) => Some(Panel::Settings),
            _ => None,
        };
        self.focus.focus(window, cx);
        cx.notify();
    }

    pub fn check_access(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if !self.real() || self.importing.is_some() {
            return;
        }
        let new = contacts::access();
        if self.access != new {
            self.access = new;
            if new == Access::Authorized {
                self.resolve_contacts(false, window, cx);
            } else {
                self.resolving = None;
                self.contact_names.clear();
                self.clear_photos(cx);
                self.contact_feedback = None;
                self.apply_names(window, cx);
            }
            cx.notify();
        }
    }

    pub fn resolve_contacts(&mut self, request: bool, window: &mut Window, cx: &mut Context<Self>) {
        if !self.real() || self.importing.is_some() || self.resolving.is_some() {
            return;
        }
        if request && matches!(self.access, Access::Denied | Access::Restricted) {
            cx.open_url("x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts");
            return;
        }
        let addresses: Vec<_> = self
            .library
            .as_ref()
            .unwrap()
            .data
            .people
            .iter()
            .map(|p| p.address.clone())
            .collect();
        let total = addresses.iter().collect::<HashSet<_>>().len();
        let cancel = Job::start(&mut self.resolving);
        let flag = cancel.clone();
        let task = cx
            .background_executor()
            .spawn(async move { contacts::resolve(&addresses, request, &flag) });
        cx.spawn_in(window, async move |this, cx| {
            let result = task.await;
            let _ = this.update_in(cx, |app, window, cx| {
                if cancel.load(Ordering::Acquire) {
                    return;
                }
                app.resolving = None;
                app.access = contacts::access();
                app.contact_names.clear();
                app.clear_photos(cx);
                app.contact_feedback = Some(match result {
                    Ok(resolution) => {
                        let mut note = format!(
                            "Matched {} of {total} addresses. {} photos.",
                            resolution.names.len(),
                            resolution.thumbnails.len()
                        );
                        if resolution.ambiguous_count > 0 {
                            note.push_str(&format!(
                                " {} addresses matched multiple contacts.",
                                resolution.ambiguous_count
                            ));
                        }
                        app.contact_names = resolution.names;
                        let mut images = HashMap::new();
                        for person in &app.library.as_ref().unwrap().data.people {
                            if let Some(bytes) = resolution.thumbnails.get(&person.address) {
                                let format = if bytes.starts_with(b"\x89PNG") {
                                    ImageFormat::Png
                                } else if bytes.starts_with(b"II") || bytes.starts_with(b"MM") {
                                    ImageFormat::Tiff
                                } else {
                                    ImageFormat::Jpeg
                                };
                                images.insert(
                                    person.id.clone(),
                                    Arc::new(Image::from_bytes(format, bytes.clone())).into(),
                                );
                            }
                        }
                        app.photos = Rc::new(images);
                        note
                    }
                    Err(err) => err,
                });
                app.apply_names(window, cx);
            });
        })
        .detach();
        cx.notify();
    }

    fn clear_photos(&mut self, cx: &mut App) {
        for image in self.photos.values() {
            image.remove_asset(cx);
        }
        self.photos = Rc::default();
    }

    fn apply_names(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        self.engine = None;
        if let Some(lib) = &mut self.library {
            lib.names.apply(
                Arc::make_mut(&mut lib.data),
                &self.prefs,
                &self.contact_names,
            );
            self.refresh_stats(window, cx);
        }
    }

    fn persist(&mut self) {
        if !self.sample()
            && let Err(err) = self.preference_file.save(&self.prefs)
        {
            self.error = Some(format!("Could not save preferences. {err}"));
        }
    }

    pub fn toggle_exclusion(
        &mut self,
        scope: Scope,
        undo: bool,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let name = self.scope_name(&scope).unwrap_or_else(|| match &scope {
            Scope::Person(id) | Scope::Group(id) => id.clone(),
            Scope::All => String::new(),
        });
        self.prefs.toggle(&scope);
        self.undo = if undo {
            None
        } else {
            let verb = if self.prefs.is_excluded(&scope) {
                "excluded"
            } else {
                "included"
            };
            Some((scope, format!("{name} {verb}")))
        };
        self.persist();
        self.engine = None;
        self.refresh_stats(window, cx);
        cx.notify();
    }

    pub fn edit_label(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let label = self.prefs.label(&self.scope()).cloned().unwrap_or_default();
        self.label_input.update(cx, |input, cx| {
            input.set_value(label, window, cx);
            input.focus(window, cx);
        });
        self.panel = Some(Panel::Label);
        cx.notify();
    }

    pub fn save_label(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        self.prefs
            .set_label(&self.scope(), &self.label_input.read(cx).value());
        self.persist();
        self.dismiss(window, cx);
        self.apply_names(window, cx);
    }

    pub fn forget(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if let Err(err) = self.preference_file.save(&Preferences::default()) {
            self.error = Some(format!("Could not clear saved preferences. {err}"));
            cx.notify();
            return;
        }
        self.revision += 1;
        self.importing = None;
        self.resolving = None;
        self.calculation = None;
        self.reset_word(true);
        self.label_input
            .update(cx, |input, cx| input.set_value("", window, cx));
        self.engine = None;
        self.library = None;
        self.people = Arc::default();
        self.groups.clear();
        self.views.clear();
        self.scrolls.clear();
        self.valid_reports.clear();
        self.pending_reports.clear();
        self.range = None;
        self.prefs = Preferences::default();
        self.contact_names.clear();
        self.clear_photos(cx);
        self.contact_feedback = None;
        self.undo = None;
        self.error = None;
        self.contact_prompt_dismissed = false;
        self.notes_dismissed = false;
        self.analyze_emojis = false;
        self.panel = None;
        self.section = Section::Overview;
        self.people_browser.reset(window, cx);
        self.group_browser.reset(window, cx);
        self.focus.focus(window, cx);
        cx.notify();
    }

    fn resume_word(&mut self, cx: &mut Context<Self>) {
        if self.section != Section::Overview
            && self.browser().detail.is_some()
            && let Some(word) = self.browser().submitted_word.clone()
        {
            self.count_word(word, cx);
        }
    }

    pub fn reset_word(&mut self, retain_query: bool) {
        self.searching = None;
        self.word_result = None;
        if !retain_query {
            self.browser_mut().submitted_word = None;
        }
    }

    pub fn submit_word(&mut self, cx: &mut Context<Self>) {
        let word = self.browser().word_input.read(cx).value().trim().to_owned();
        self.count_word(word, cx);
    }

    fn count_word(&mut self, word: String, cx: &mut Context<Self>) {
        let Some(Library {
            source: Source::Database(path),
            ..
        }) = &self.library
        else {
            return;
        };
        if word.is_empty()
            || self.scope() == Scope::All
            || self.importing.is_some()
            || self.calculation.is_some()
        {
            return;
        }
        let (Some(engine), Some(range)) = (self.engine.clone(), self.range) else {
            return;
        };
        let scope = self.scope();
        let path = path.clone();
        self.browser_mut().submitted_word = Some(word.clone());
        self.word_result = None;
        let cancel = Job::start(&mut self.searching);
        let flag = cancel.clone();
        let task = cx.background_executor().spawn(async move {
            let messages = engine.searchable_messages(&scope, &range);
            words::count(&word, &messages, &path, &flag)
        });
        cx.spawn(async move |this, cx| {
            let result = task.await;
            let _ = this.update(cx, |app, cx| {
                if !cancel.load(Ordering::Acquire) {
                    app.searching = None;
                    app.word_result = Some(result);
                    cx.notify();
                }
            });
        })
        .detach();
        cx.notify();
    }
}

#[cfg(test)]
#[path = "workflow_tests.rs"]
mod workflow_tests;
