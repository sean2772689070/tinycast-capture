use std::sync::LazyLock;

use regex_lite::Regex;

use crate::geometry::Rect;

pub const TEXT: u32 = 0;
pub const FACE: u32 = 1;
pub const TILE: u32 = 2;

pub struct Observation<'a> {
    pub rect: Rect,
    pub text: &'a str,
    pub kind: u32,
}

pub fn masks(observations: &[Observation<'_>], selection: Rect) -> Vec<Rect> {
    static IDENTIFIER: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(
            r"(?i)([\w.+-]+@[\w.-]+\.[a-z]{2,}|\b(?:\+?\d[\d ()-]{7,}\d)[xX]?\b|\d{17}[\dXx]|(?:微信号|身份证|手机号|电话|邮箱|姓名)\s*[:：])",
        )
        .expect("static redaction patterns")
    });

    let text: Vec<_> = observations.iter().filter(|obs| obs.kind == TEXT).collect();
    let mut masks: Vec<_> = text
        .iter()
        .filter(|obs| IDENTIFIER.is_match(obs.text))
        .map(|obs| obs.rect.padded(2.0))
        .collect();

    for obs in observations {
        let rect = obs.rect;
        if obs.kind == FACE {
            masks.push(rect.padded(rect.w.min(rect.h) * 0.18));
            continue;
        }
        if obs.kind != TILE || !(18.0..=76.0).contains(&rect.w) || !(18.0..=76.0).contains(&rect.h)
        {
            continue;
        }
        let mid = rect.x + rect.w / 2.0;
        let lane = (mid - selection.x) / selection.w.max(1.0);
        if (0.38..0.62).contains(&lane) {
            continue;
        }

        // A small thumbnail alone is ambiguous. Require a nearby message aligned with it.
        let left = lane < 0.5;
        let adjacent = text.iter().copied().filter(|line| {
            let gap = if left {
                line.rect.x - rect.right()
            } else {
                rect.x - line.rect.right()
            };
            let offset = line.rect.y - rect.y;
            (0.0..=42.0).contains(&gap)
                && (-6.0..=rect.h + 15.0).contains(&offset)
                && line.rect.h < rect.h
        });
        let mut adjacent: Vec<_> = adjacent.collect();
        adjacent.sort_unstable_by(|a, b| a.rect.y.total_cmp(&b.rect.y));
        if adjacent.is_empty() {
            continue;
        }
        masks.push(rect.padded(2.0));

        // A short, smaller first line above a nearby message is a possible nickname.
        if let [name, body, ..] = adjacent.as_slice() {
            let name_edge = if left { name.rect.x } else { name.rect.right() };
            let body_edge = if left { body.rect.x } else { body.rect.right() };
            let gap = body.rect.y - name.rect.bottom();
            if name.rect.y <= rect.y + rect.h * 0.35
                && name.rect.h <= body.rect.h
                && (0.0..=20.0).contains(&gap)
                && (name_edge - body_edge).abs() < 17.0
                && name.text.chars().count() <= 22
            {
                masks.push(name.rect.padded(2.0));
            }
        }
    }

    masks
        .into_iter()
        .map(|rect| rect.intersect(selection))
        .filter(|rect| rect.has_area())
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn item(kind: u32, text: &str, x: f64, y: f64, w: f64, h: f64) -> Observation<'_> {
        Observation {
            rect: Rect { x, y, w, h },
            text,
            kind,
        }
    }

    #[test]
    fn masks_detected_faces_and_plausible_chat_identifiers() {
        let list = [
            item(TILE, "", 25.0, 40.0, 39.0, 39.0),
            item(TEXT, "小明", 75.0, 41.0, 22.0, 10.0),
            item(TEXT, "截图测试消息", 74.0, 59.0, 94.0, 15.0),
            item(TEXT, "name@example.com", 85.0, 120.0, 105.0, 13.0),
            item(FACE, "", 190.0, 155.0, 27.0, 28.0),
            item(TILE, "", 14.0, 217.0, 30.0, 30.0),
        ];
        let selection = Rect {
            x: 0.0,
            y: 0.0,
            w: 400.0,
            h: 300.0,
        };
        let hidden = masks(&list, selection);
        assert_eq!(hidden.len(), 4);
        assert!(
            hidden
                .iter()
                .any(|r| r.contains(crate::geometry::Point { x: 82.0, y: 45.0 }))
        );
        assert!(
            !hidden
                .iter()
                .any(|r| r.contains(crate::geometry::Point { x: 100.0, y: 65.0 }))
        );
    }
}
