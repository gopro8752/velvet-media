/// Make a title safe as a newznab `q=`: "&"→"and", punctuation→spaces,
/// collapsed, lowercased — "HIS & HERS" → "his and hers".
pub fn sanitize_query(title: &str) -> String {
    let mut out = String::with_capacity(title.len() + 8);
    let mut last_space = true;
    for c in title.to_lowercase().replace('&', " and ").chars() {
        if c.is_ascii_alphanumeric() {
            out.push(c);
            last_space = false;
        } else if !last_space {
            out.push(' ');
            last_space = true;
        }
    }
    out.trim_end().to_string()
}

pub fn canonical_series_title(title: &str) -> String {
    title
        .to_lowercase()
        .replace('&', "and")
        .chars()
        .filter(|c| c.is_alphanumeric())
        .collect()
}

pub fn series_release_matches(
    release: &str,
    title: &str,
    year: Option<&str>,
    season: u32,
    episode: u32,
) -> bool {
    let expected = canonical_series_title(title);
    if expected.is_empty() {
        return false;
    }
    let Some((mut prefix, release_season, release_episode)) = series_episode_identity(release)
    else {
        return false;
    };
    if (release_season, release_episode) != (season, episode) {
        return false;
    }
    // Scene/uploader tags sometimes precede the actual show name.
    while let Some(rest) = prefix.strip_prefix('[') {
        let Some(end) = rest.find(']') else {
            break;
        };
        prefix = rest[end + 1..].trim_start_matches(|c: char| !c.is_alphanumeric() && c != '[');
    }
    if canonical_series_title(prefix) == expected {
        return true;
    }
    // A release may disambiguate reboots by the show's first-air year.
    // Only remove this suffix after trying the full title (e.g. "1883").
    let words = sanitize_query(prefix);
    if let Some((name, release_year)) = words.rsplit_once(' ') {
        if release_year.len() == 4 && release_year.bytes().all(|b| b.is_ascii_digit()) {
            return canonical_series_title(name) == expected && year == Some(release_year);
        }
    }
    false
}

pub fn series_episode_identity(release: &str) -> Option<(&str, u32, u32)> {
    let lower = release.to_ascii_lowercase();
    let bytes = lower.as_bytes();
    for start in 0..bytes.len() {
        if start > 0 && bytes[start - 1].is_ascii_alphanumeric() {
            continue;
        }
        let mut pos = start;
        let prefixed = bytes[pos] == b's';
        if prefixed {
            pos += 1;
        }
        let Some(release_season) = episode_number(bytes, &mut pos) else {
            continue;
        };
        if prefixed {
            while bytes
                .get(pos)
                .is_some_and(|b| matches!(b, b' ' | b'.' | b'_' | b'-'))
            {
                pos += 1;
            }
        }
        let separator = if prefixed { b'e' } else { b'x' };
        if bytes.get(pos) != Some(&separator) {
            continue;
        }
        pos += 1;
        let Some(release_episode) = episode_number(bytes, &mut pos) else {
            continue;
        };
        if bytes.get(pos).is_some_and(u8::is_ascii_alphanumeric) {
            continue;
        }
        return Some((release[..start].trim(), release_season, release_episode));
    }
    None
}

pub fn episode_number(bytes: &[u8], pos: &mut usize) -> Option<u32> {
    let start = *pos;
    let mut value = 0u32;
    while let Some(digit) = bytes.get(*pos).filter(|b| b.is_ascii_digit()) {
        value = value.checked_mul(10)?.checked_add((digit - b'0') as u32)?;
        *pos += 1;
    }
    (*pos > start).then_some(value)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn match_title_year_and_coordinates() {
        assert!(series_release_matches(
            "[tag] A.Show.2014.S01E02.720p",
            "A Show",
            Some("2014"),
            1,
            2
        ));
        assert!(!series_release_matches(
            "A.Show.2014.S01E02",
            "A Show",
            Some("2021"),
            1,
            2
        ));
        assert!(!series_release_matches(
            "A.Show.1x020",
            "A Show",
            None,
            1,
            2
        ));
        assert!(series_episode_identity("S99999999999999999999E2").is_none());
    }
}
