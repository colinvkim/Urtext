use gpui::{prelude::*, *};
use gpui_component::{
    Icon, IconName, Sizable,
    button::{Button, ButtonCustomVariant, ButtonVariants},
};

pub const PAPER: u32 = 0xf5f4f0;
pub const CARD: u32 = 0xfffefb;
pub const INK: u32 = 0x232a27;
pub const MUTED: u32 = 0x65706a;
pub const LINE: u32 = 0xdadfd8;
pub const GREEN: u32 = 0x17664e;
pub const PALE: u32 = 0xe4eee6;

pub fn row() -> Div {
    div().flex().flex_row().items_center()
}
pub fn column() -> Div {
    div().flex().flex_col()
}
pub fn small(label: impl Into<SharedString>) -> Div {
    let label = label.into();
    div()
        .text_size(px(13.))
        .text_color(rgb(MUTED))
        .child(text!(id = label.clone(), label))
}
pub fn heading(text: impl Into<SharedString>) -> Div {
    let text = text.into();
    div()
        .text_size(px(32.))
        .line_height(px(40.))
        .font_weight(FontWeight::SEMIBOLD)
        .text_color(rgb(INK))
        .child(text!(id = text.clone(), text))
}
pub fn subheading(text: impl Into<SharedString>) -> Div {
    let text = text.into();
    div()
        .text_size(px(16.))
        .font_weight(FontWeight::SEMIBOLD)
        .child(text!(id = text.clone(), text))
}
pub fn card() -> Div {
    column()
        .p_5()
        .gap_3()
        .rounded_xl()
        .border_1()
        .border_color(rgb(LINE))
        .bg(rgb(CARD))
}
pub fn icon(name: IconName, size: f32) -> Icon {
    Icon::new(name).size(px(size))
}
pub fn button(id: impl Into<ElementId>, label: impl Into<SharedString>) -> Button {
    Button::new(id).label(label).small()
}
pub fn primary(id: impl Into<ElementId>, label: impl Into<SharedString>, cx: &App) -> Button {
    Button::new(id).label(label).custom(
        ButtonCustomVariant::new(cx)
            .color(rgb(GREEN).into())
            .foreground(rgb(0xffffff).into())
            .hover(rgb(0x115840).into())
            .active(rgb(0x104232).into()),
    )
}
pub fn icon_button(id: &'static str, label: &'static str, name: IconName) -> Button {
    Button::new(id)
        .icon(name)
        .accessibility_label(label)
        .tooltip(label)
        .ghost()
        .small()
}
pub fn avatar(name: &str, group: bool, photo: Option<&ImageSource>, size: f32) -> Div {
    let mut base = row()
        .justify_center()
        .flex_shrink_0()
        .size(px(size))
        .rounded_full()
        .overflow_hidden();
    if let Some(photo) = photo {
        return base.child(img(photo.clone()).size_full().object_fit(ObjectFit::Cover));
    }
    let colors = [
        (0xe2eee8, 0x356953),
        (0xf1e6da, 0x865333),
        (0xe3e9f2, 0x4f6080),
        (0xefe3e7, 0x854f68),
    ];
    let i = name
        .bytes()
        .fold(0usize, |a, b| a.wrapping_mul(31).wrapping_add(b as usize))
        % colors.len();
    base = base.bg(rgb(colors[i].0)).text_color(rgb(colors[i].1));
    if group {
        base.child(icon(IconName::Inbox, size * 0.46))
    } else if name.starts_with('+') || name.chars().next().is_some_and(|c| c.is_ascii_digit()) {
        base.child(icon(IconName::User, size * 0.46))
    } else {
        let initials: String = name
            .split_whitespace()
            .take(2)
            .filter_map(|s| s.chars().next())
            .flat_map(char::to_uppercase)
            .collect();
        base.text_size(px(size * 0.36))
            .font_weight(FontWeight::SEMIBOLD)
            .child(initials)
    }
}

pub(crate) use crate::reports::format::number;
