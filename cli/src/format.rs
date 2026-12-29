pub const BYTES_PER_GB: f64 = 1_073_741_824.0; // GiB (matches df -h)
pub const BYTES_PER_MB: f64 = 1_048_576.0;
pub const BYTES_PER_KB: f64 = 1_024.0;

pub fn to_gb(bytes: i64) -> f64 {
    bytes as f64 / BYTES_PER_GB
}

pub fn from_gb(gb: f64) -> i64 {
    (gb * BYTES_PER_GB).round() as i64
}

pub fn compact(bytes: i64) -> String {
    let abs_bytes = (bytes as f64).abs();
    let sign = if bytes < 0 { "-" } else { "" };
    if abs_bytes >= BYTES_PER_GB {
        let val = abs_bytes / BYTES_PER_GB;
        if val >= 100.0 {
            format!("{sign}{val:.0}G")
        } else {
            format!("{sign}{val:.1}G")
        }
    } else if abs_bytes >= BYTES_PER_MB {
        format!("{sign}{:.0}M", abs_bytes / BYTES_PER_MB)
    } else if abs_bytes >= BYTES_PER_KB {
        format!("{sign}{:.0}K", abs_bytes / BYTES_PER_KB)
    } else {
        format!("{bytes}B")
    }
}

pub fn human(bytes: i64) -> String {
    let abs_bytes = (bytes as f64).abs();
    let sign = if bytes < 0 { "-" } else { "" };
    if abs_bytes >= BYTES_PER_GB {
        format!("{sign}{:.2} GB", abs_bytes / BYTES_PER_GB)
    } else if abs_bytes >= BYTES_PER_MB {
        format!("{sign}{:.1} MB", abs_bytes / BYTES_PER_MB)
    } else if abs_bytes >= BYTES_PER_KB {
        format!("{sign}{:.0} KB", abs_bytes / BYTES_PER_KB)
    } else {
        format!("{bytes} B")
    }
}

pub fn signed_delta(bytes: i64) -> String {
    if bytes == 0 {
        return "0 B".to_string();
    }
    let prefix = if bytes > 0 { "+" } else { "" };
    format!("{prefix}{}", human(bytes))
}

pub fn render_sparkline(values: &[f64], width: usize) -> String {
    const BLOCKS: [char; 8] = ['▁', '▂', '▃', '▄', '▅', '▆', '▇', '█'];
    if values.is_empty() || width == 0 {
        return String::new();
    }
    let sampled: Vec<f64> = if values.len() <= width {
        values.to_vec()
    } else {
        let step = (values.len() - 1) as f64 / (width.saturating_sub(1).max(1)) as f64;
        (0..width)
            .map(|i| values[(i as f64 * step).round() as usize])
            .collect()
    };

    let min_v = sampled.iter().copied().fold(f64::INFINITY, f64::min);
    let max_v = sampled.iter().copied().fold(f64::NEG_INFINITY, f64::max);
    let span = max_v - min_v;

    sampled
        .into_iter()
        .map(|v| {
            if span <= 0.0001 {
                BLOCKS[3]
            } else {
                let norm = (v - min_v) / span;
                let idx =
                    ((norm * (BLOCKS.len() - 1) as f64).round() as usize).min(BLOCKS.len() - 1);
                BLOCKS[idx]
            }
        })
        .collect()
}

pub fn pad_right(s: &str, width: usize) -> String {
    if s.chars().count() >= width {
        s.to_string()
    } else {
        format!("{s}{}", " ".repeat(width - s.chars().count()))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn formats_bytes_like_swift() {
        assert_eq!(human(0), "0 B");
        assert_eq!(human(1024), "1 KB");
        assert_eq!(human(1_048_576), "1.0 MB");
        assert_eq!(human(1_073_741_824), "1.00 GB");
        assert_eq!(signed_delta(0), "0 B");
        assert_eq!(signed_delta(1_073_741_824), "+1.00 GB");
        assert_eq!(signed_delta(-1_048_576), "-1.0 MB");
        assert_eq!(compact(2_684_354_560), "2.5G");
    }

    #[test]
    fn renders_sparkline() {
        assert_eq!(render_sparkline(&[1.0, 2.0, 3.0], 8), "▁▅█");
        assert_eq!(render_sparkline(&[5.0, 5.0], 8), "▄▄");
    }
}
