use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use thiserror::Error;

use crate::format;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DiskSnapshot {
    pub timestamp: DateTime<Utc>,
    pub volume_path: String,
    pub total_bytes: i64,
    pub hard_available_bytes: i64,
    pub important_available_bytes: i64,
    pub purgeable_bytes: i64,
    pub used_bytes: i64,
    pub vm_swap_used_bytes: i64,
    pub vm_swap_total_bytes: i64,
    pub apfs_snapshot_count: i64,
}

impl DiskSnapshot {
    pub fn hard_available_gb(&self) -> f64 {
        format::to_gb(self.hard_available_bytes)
    }

    pub fn purgeable_gb(&self) -> f64 {
        format::to_gb(self.purgeable_bytes)
    }

    pub fn used_percentage(&self) -> f64 {
        if self.total_bytes <= 0 {
            return 0.0;
        }
        ((self.total_bytes - self.hard_available_bytes) as f64 / self.total_bytes as f64) * 100.0
    }
}

#[derive(Debug, Error)]
pub enum DiskMetricsError {
    #[error("statfs/statvfs failed for {path}: {message}")]
    StatFailed { path: String, message: String },
}

pub struct DiskMetrics;

impl DiskMetrics {
    pub fn sample(
        volume_path: &str,
        force_snapshot_check: bool,
    ) -> Result<DiskSnapshot, DiskMetricsError> {
        #[cfg(target_os = "macos")]
        {
            sample_macos(volume_path, force_snapshot_check)
        }
        #[cfg(target_os = "linux")]
        {
            let _ = force_snapshot_check;
            sample_linux(volume_path)
        }
        #[cfg(not(any(target_os = "macos", target_os = "linux")))]
        {
            let _ = force_snapshot_check;
            sample_linux(volume_path)
        }
    }
}

#[cfg(not(target_os = "macos"))]
fn sample_linux(volume_path: &str) -> Result<DiskSnapshot, DiskMetricsError> {
    use std::ffi::CString;

    let c_path = CString::new(volume_path).map_err(|_| DiskMetricsError::StatFailed {
        path: volume_path.to_string(),
        message: "invalid path containing NUL byte".to_string(),
    })?;

    let mut stat: libc::statvfs = unsafe { std::mem::zeroed() };
    let rc = unsafe { libc::statvfs(c_path.as_ptr(), &mut stat) };
    if rc != 0 {
        let err = std::io::Error::last_os_error();
        return Err(DiskMetricsError::StatFailed {
            path: volume_path.to_string(),
            message: err.to_string(),
        });
    }

    let block_size = if stat.f_frsize > 0 {
        stat.f_frsize as i128
    } else {
        stat.f_bsize as i128
    };
    let total_bytes = (stat.f_blocks as i128 * block_size).min(i64::MAX as i128) as i64;
    let hard_available_bytes = (stat.f_bavail as i128 * block_size).min(i64::MAX as i128) as i64;
    let used_bytes = (total_bytes - hard_available_bytes).max(0);
    let (swap_used, swap_total) = sample_linux_swap();

    Ok(DiskSnapshot {
        timestamp: Utc::now(),
        volume_path: volume_path.to_string(),
        total_bytes,
        hard_available_bytes,
        important_available_bytes: hard_available_bytes,
        purgeable_bytes: 0,
        used_bytes,
        vm_swap_used_bytes: swap_used,
        vm_swap_total_bytes: swap_total,
        apfs_snapshot_count: 0,
    })
}

#[cfg(not(target_os = "macos"))]
fn sample_linux_swap() -> (i64, i64) {
    let Ok(content) = std::fs::read_to_string("/proc/meminfo") else {
        return (0, 0);
    };
    parse_proc_meminfo_swap(&content)
}

#[cfg(any(not(target_os = "macos"), test))]
fn parse_proc_meminfo_swap(content: &str) -> (i64, i64) {
    let mut swap_total_kb: i64 = 0;
    let mut swap_free_kb: i64 = 0;
    for line in content.lines() {
        if let Some(rest) = line.strip_prefix("SwapTotal:") {
            if let Some(v) = rest.split_whitespace().next().and_then(|s| s.parse().ok()) {
                swap_total_kb = v;
            }
        } else if let Some(rest) = line.strip_prefix("SwapFree:") {
            if let Some(v) = rest.split_whitespace().next().and_then(|s| s.parse().ok()) {
                swap_free_kb = v;
            }
        }
    }
    let total = swap_total_kb.saturating_mul(1024);
    let used = swap_total_kb
        .saturating_sub(swap_free_kb)
        .max(0)
        .saturating_mul(1024);
    (used, total)
}

#[cfg(target_os = "macos")]
fn sample_macos(
    volume_path: &str,
    force_snapshot_check: bool,
) -> Result<DiskSnapshot, DiskMetricsError> {
    use std::ffi::CString;

    let c_path = CString::new(volume_path).map_err(|_| DiskMetricsError::StatFailed {
        path: volume_path.to_string(),
        message: "invalid path containing NUL byte".to_string(),
    })?;

    let mut fs: libc::statfs = unsafe { std::mem::zeroed() };
    let rc = unsafe { libc::statfs(c_path.as_ptr(), &mut fs) };
    if rc != 0 {
        let err = std::io::Error::last_os_error();
        return Err(DiskMetricsError::StatFailed {
            path: volume_path.to_string(),
            message: err.to_string(),
        });
    }

    let block_size = fs.f_bsize as i128;
    let total_bytes = (fs.f_blocks as i128 * block_size).min(i64::MAX as i128) as i64;
    let hard_available_bytes = (fs.f_bavail as i128 * block_size).min(i64::MAX as i128) as i64;
    let used_bytes = (total_bytes - hard_available_bytes).max(0);
    let important_available_bytes =
        macos_important_available_bytes(volume_path).unwrap_or(hard_available_bytes);
    let purgeable_bytes = (important_available_bytes - hard_available_bytes).max(0);
    let (swap_used, swap_total) = sample_macos_swap();
    let now = Utc::now();
    let apfs_snapshot_count = sample_apfs_snapshot_count(volume_path, force_snapshot_check, now);

    Ok(DiskSnapshot {
        timestamp: now,
        volume_path: volume_path.to_string(),
        total_bytes,
        hard_available_bytes,
        important_available_bytes,
        purgeable_bytes,
        used_bytes,
        vm_swap_used_bytes: swap_used,
        vm_swap_total_bytes: swap_total,
        apfs_snapshot_count,
    })
}

/// Reads macOS "available for important usage" (hard available + APFS purgeable)
/// through Foundation's NSURLVolumeAvailableCapacityForImportantUsageKey, matching
/// the previous Swift DiskMetrics implementation. Returns None when the value
/// cannot be read so callers can fall back to the strict statfs headroom.
#[cfg(target_os = "macos")]
fn macos_important_available_bytes(volume_path: &str) -> Option<i64> {
    use std::ffi::{c_char, c_void, CString};

    #[link(name = "Foundation", kind = "framework")]
    extern "C" {}

    #[link(name = "objc", kind = "dylib")]
    extern "C" {
        fn objc_getClass(name: *const c_char) -> *mut c_void;
        fn sel_registerName(name: *const c_char) -> *mut c_void;
        fn objc_msgSend();
        fn objc_autoreleasePoolPush() -> *mut c_void;
        fn objc_autoreleasePoolPop(pool: *mut c_void);
    }

    type Id = *mut c_void;
    type Sel = *mut c_void;

    unsafe fn class(name: &str) -> Id {
        let c = CString::new(name).unwrap();
        objc_getClass(c.as_ptr())
    }
    unsafe fn sel(name: &str) -> Sel {
        let c = CString::new(name).unwrap();
        sel_registerName(c.as_ptr())
    }
    unsafe fn send_id_id(receiver: Id, selector: Sel, arg: Id) -> Id {
        let f: unsafe extern "C" fn(Id, Sel, Id) -> Id =
            std::mem::transmute(objc_msgSend as unsafe extern "C" fn());
        f(receiver, selector, arg)
    }
    unsafe fn send_id_id_id(receiver: Id, selector: Sel, a: Id, b: Id) -> Id {
        let f: unsafe extern "C" fn(Id, Sel, Id, Id) -> Id =
            std::mem::transmute(objc_msgSend as unsafe extern "C" fn());
        f(receiver, selector, a, b)
    }
    unsafe fn send_i64(receiver: Id, selector: Sel) -> i64 {
        let f: unsafe extern "C" fn(Id, Sel) -> i64 =
            std::mem::transmute(objc_msgSend as unsafe extern "C" fn());
        f(receiver, selector)
    }

    let path = CString::new(volume_path).ok()?;
    unsafe {
        let pool = objc_autoreleasePoolPush();
        let result = (|| {
            let ns_path = send_id_id(
                class("NSString"),
                sel("stringWithUTF8String:"),
                path.as_ptr() as Id,
            );
            if ns_path.is_null() {
                return None;
            }
            let url = send_id_id(class("NSURL"), sel("fileURLWithPath:"), ns_path);
            if url.is_null() {
                return None;
            }
            let key = send_id_id(
                class("NSString"),
                sel("stringWithUTF8String:"),
                c"NSURLVolumeAvailableCapacityForImportantUsageKey".as_ptr() as Id,
            );
            let keys = send_id_id(class("NSArray"), sel("arrayWithObject:"), key);
            let values = send_id_id_id(
                url,
                sel("resourceValuesForKeys:error:"),
                keys,
                std::ptr::null_mut(),
            );
            if values.is_null() {
                return None;
            }
            let number = send_id_id(values, sel("objectForKey:"), key);
            if number.is_null() {
                return None;
            }
            let value = send_i64(number, sel("longLongValue"));
            if value > 0 {
                Some(value)
            } else {
                None
            }
        })();
        objc_autoreleasePoolPop(pool);
        result
    }
}

#[cfg(target_os = "macos")]
fn sample_macos_swap() -> (i64, i64) {
    #[repr(C)]
    struct XswUsage {
        xsu_total: u64,
        xsu_avail: u64,
        xsu_used: u64,
        xsu_pagesize: u32,
        xsu_encrypted: i32,
    }

    let name = std::ffi::CString::new("vm.swapusage").unwrap();
    let mut usage = XswUsage {
        xsu_total: 0,
        xsu_avail: 0,
        xsu_used: 0,
        xsu_pagesize: 0,
        xsu_encrypted: 0,
    };
    let mut size = std::mem::size_of::<XswUsage>();
    let rc = unsafe {
        libc::sysctlbyname(
            name.as_ptr(),
            (&mut usage as *mut XswUsage).cast(),
            &mut size,
            std::ptr::null_mut(),
            0,
        )
    };
    if rc != 0 {
        return (0, 0);
    }
    (
        usage.xsu_used.min(i64::MAX as u64) as i64,
        usage.xsu_total.min(i64::MAX as u64) as i64,
    )
}

#[cfg(target_os = "macos")]
fn sample_apfs_snapshot_count(volume_path: &str, force: bool, now: DateTime<Utc>) -> i64 {
    use std::collections::HashMap;
    use std::process::Command;
    use std::sync::{Mutex, OnceLock};

    type SnapshotCache = Mutex<HashMap<String, (DateTime<Utc>, i64)>>;
    static CACHE: OnceLock<SnapshotCache> = OnceLock::new();
    let cache = CACHE.get_or_init(|| Mutex::new(HashMap::new()));

    if !force {
        if let Ok(guard) = cache.lock() {
            if let Some((ts, count)) = guard.get(volume_path) {
                if (now - *ts).num_seconds() < 300 {
                    return *count;
                }
            }
        }
    }

    let count = Command::new("/usr/bin/tmutil")
        .args(["listlocalsnapshots", volume_path])
        .output()
        .ok()
        .filter(|out| out.status.success())
        .map(|out| {
            String::from_utf8_lossy(&out.stdout)
                .lines()
                .filter(|line| line.contains("com.apple.TimeMachine."))
                .count() as i64
        })
        .unwrap_or(0);

    if let Ok(mut guard) = cache.lock() {
        guard.insert(volume_path.to_string(), (now, count));
    }
    count
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn samples_root_volume() {
        let snap = DiskMetrics::sample("/", false).unwrap();
        assert!(snap.total_bytes > 0);
        assert!(snap.hard_available_bytes >= 0);
        assert_eq!(snap.volume_path, "/");
    }

    #[test]
    fn parses_proc_meminfo_swap() {
        let sample = "MemTotal:       16000000 kB\nSwapTotal:       4194304 kB\nSwapFree:        3145728 kB\n";
        let (used, total) = parse_proc_meminfo_swap(sample);
        assert_eq!(total, 4194304 * 1024);
        assert_eq!(used, 1048576 * 1024);
    }
}
