use std::cell::RefCell;
use std::collections::HashMap;

use chrono::NaiveDate;
use objc2::rc::Retained;
use objc2_foundation::{
    NSCalendar, NSDate, NSDateFormatter, NSLocale, NSNumber, NSNumberFormatter,
    NSNumberFormatterStyle, NSString, NSTimeZone,
};

thread_local! {
    static DATES: RefCell<HashMap<&'static str, Retained<NSDateFormatter>>> = RefCell::default();
    static NUMBERS: Retained<NSNumberFormatter> = {
        let formatter = NSNumberFormatter::new();
        formatter.setNumberStyle(NSNumberFormatterStyle::DecimalStyle);
        formatter
    };
}

pub(crate) fn number(value: usize) -> String {
    NUMBERS.with(|fmt| {
        fmt.stringFromNumber(&NSNumber::new_usize(value))
            .map_or_else(|| value.to_string(), |text| text.to_string())
    })
}

fn formatter(template: &str, locale: &NSLocale) -> Retained<NSDateFormatter> {
    let fmt = NSDateFormatter::new();
    fmt.setLocale(Some(locale));
    let calendar = NSCalendar::calendarWithIdentifier(&NSString::from_str("gregorian"));
    fmt.setCalendar(calendar.as_deref());
    fmt.setTimeZone(Some(&NSTimeZone::timeZoneForSecondsFromGMT(0)));
    fmt.setLocalizedDateFormatFromTemplate(&NSString::from_str(template));
    fmt
}

fn formatted(seconds: i64, template: &'static str) -> String {
    DATES.with_borrow_mut(|cache| {
        let fmt = cache
            .entry(template)
            .or_insert_with(|| formatter(template, &NSLocale::currentLocale()));
        fmt.stringFromDate(&NSDate::dateWithTimeIntervalSince1970(seconds as f64))
            .to_string()
    })
}

pub(crate) fn date(date: NaiveDate, template: &'static str) -> String {
    // Buckets already carry local calendar dates. Represent their fields in UTC on both sides.
    formatted(
        date.and_hms_opt(0, 0, 0).unwrap().and_utc().timestamp(),
        template,
    )
}

pub(crate) fn date_label(date_value: NaiveDate) -> String {
    date(date_value, "yMMMd")
}

pub(crate) fn hour(hour: usize) -> String {
    formatted((hour * 3600) as i64, "jmm")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hour_labels_follow_the_system_locale() {
        let instant = NSDate::dateWithTimeIntervalSince1970(18. * 3600.);
        let render = |locale: &str| {
            formatter(
                "jmm",
                &NSLocale::localeWithLocaleIdentifier(&NSString::from_str(locale)),
            )
            .stringFromDate(&instant)
            .to_string()
        };
        let us = render("en_US");
        assert!(us.contains("6:00") && us.contains("PM"), "{us}");
        assert_eq!(render("en_GB"), "18:00");
    }
}
