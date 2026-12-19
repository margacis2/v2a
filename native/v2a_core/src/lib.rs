use std::collections::{HashMap, VecDeque};
use std::ffi::{CStr, CString};
use std::os::raw::c_char;
use std::panic::catch_unwind;
use std::sync::{Mutex, OnceLock};

#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ResourcePolicy {
    pub profile_code: i32,          // 0=LowMemory, 1=Balanced, 2=Performance
    pub max_concurrency: i32,       // 1..4
    pub buffer_size_kb: i32,        // 64..512
    pub allow_ai_enhancement: i32,  // 0 or 1
    pub max_thumbnail_cache: i32,   // 40..300
    pub enable_waveform_cache: i32, // 0 or 1
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum JobLifecycleState {
    Queued = 0,
    Running = 1,
    Paused = 2,
    Completed = 3,
    Failed = 4,
    Cancelled = 5,
}

impl JobLifecycleState {
    fn from_code(code: i32) -> Option<Self> {
        match code {
            0 => Some(Self::Queued),
            1 => Some(Self::Running),
            2 => Some(Self::Paused),
            3 => Some(Self::Completed),
            4 => Some(Self::Failed),
            5 => Some(Self::Cancelled),
            _ => None,
        }
    }
}

#[derive(Debug, Clone)]
struct ScheduledJob {
    #[allow(dead_code)]
    id: String,
    priority: i32,
    size_bytes: u64,
    state: JobLifecycleState,
}

#[derive(Debug)]
struct SchedulerInstance {
    max_concurrency: i32,
    profile_code: i32,
    thermal_level: i32,
    paused_all: bool,
    queue_order: VecDeque<String>,
    jobs: HashMap<String, ScheduledJob>,
}

impl SchedulerInstance {
    fn new(max_concurrency: i32, profile_code: i32) -> Self {
        Self {
            max_concurrency: max_concurrency.clamp(1, 4),
            profile_code: profile_code.clamp(0, 2),
            thermal_level: 0,
            paused_all: false,
            queue_order: VecDeque::new(),
            jobs: HashMap::new(),
        }
    }

    fn effective_concurrency(&self) -> i32 {
        let thermal_cap = match self.thermal_level {
            level if level >= 3 => 1, // Severe / Critical
            2 => 1,                   // Moderate
            1 => 2,                   // Warm
            _ => 4,                   // Optimal / Normal
        };
        let profile_cap = match self.profile_code {
            0 => 1, // LowMemory
            1 => 2, // Balanced
            _ => 4, // Performance
        };
        self.max_concurrency.min(thermal_cap).min(profile_cap).max(1)
    }

    fn running_count(&self) -> i32 {
        self.jobs
            .values()
            .filter(|j| j.state == JobLifecycleState::Running)
            .count() as i32
    }

    fn active_count(&self) -> i32 {
        self.jobs
            .values()
            .filter(|j| {
                matches!(
                    j.state,
                    JobLifecycleState::Queued | JobLifecycleState::Running | JobLifecycleState::Paused
                )
            })
            .count() as i32
    }

    fn enqueue(&mut self, id: String, priority: i32, size_bytes: u64) -> i32 {
        if self.jobs.contains_key(&id) {
            if let Some(existing) = self.jobs.get_mut(&id) {
                if matches!(
                    existing.state,
                    JobLifecycleState::Failed | JobLifecycleState::Cancelled
                ) {
                    existing.state = JobLifecycleState::Queued;
                    existing.priority = priority;
                    existing.size_bytes = size_bytes;
                    self.queue_order.push_back(id);
                    return 1;
                }
            }
            return 0;
        }
        self.jobs.insert(
            id.clone(),
            ScheduledJob {
                id: id.clone(),
                priority,
                size_bytes,
                state: JobLifecycleState::Queued,
            },
        );
        self.queue_order.push_back(id);
        1
    }

    fn next_runnable(&mut self) -> Option<String> {
        if self.paused_all || self.running_count() >= self.effective_concurrency() {
            return None;
        }
        let mut best_idx: Option<usize> = None;
        let mut best_priority = i32::MIN;
        let mut best_size = u64::MAX;

        for (idx, id) in self.queue_order.iter().enumerate() {
            if let Some(job) = self.jobs.get(id) {
                if job.state == JobLifecycleState::Queued {
                    // Higher priority first; tie-break smaller size first for low-memory friendliness
                    if job.priority > best_priority
                        || (job.priority == best_priority && job.size_bytes < best_size)
                    {
                        best_priority = job.priority;
                        best_size = job.size_bytes;
                        best_idx = Some(idx);
                    }
                }
            }
        }

        if let Some(idx) = best_idx {
            if let Some(id) = self.queue_order.remove(idx) {
                if let Some(job) = self.jobs.get_mut(&id) {
                    job.state = JobLifecycleState::Running;
                    return Some(id);
                }
            }
        }
        None
    }

    fn mark_state(&mut self, id: &str, state: JobLifecycleState) -> i32 {
        if let Some(job) = self.jobs.get_mut(id) {
            job.state = state;
            if state == JobLifecycleState::Queued && !self.queue_order.iter().any(|x| x == id) {
                self.queue_order.push_back(id.to_string());
            }
            return 1;
        }
        0
    }

    fn cancel_all(&mut self) -> i32 {
        let mut count = 0;
        for job in self.jobs.values_mut() {
            if matches!(
                job.state,
                JobLifecycleState::Queued | JobLifecycleState::Running | JobLifecycleState::Paused
            ) {
                job.state = JobLifecycleState::Cancelled;
                count += 1;
            }
        }
        self.queue_order.clear();
        count
    }

    fn pause_all(&mut self) -> i32 {
        self.paused_all = true;
        let mut count = 0;
        for job in self.jobs.values_mut() {
            if job.state == JobLifecycleState::Queued {
                job.state = JobLifecycleState::Paused;
                count += 1;
            }
        }
        count
    }

    fn resume_all(&mut self) -> i32 {
        self.paused_all = false;
        let mut count = 0;
        let ids: Vec<String> = self.jobs.keys().cloned().collect();
        for id in ids {
            if let Some(job) = self.jobs.get_mut(&id) {
                if job.state == JobLifecycleState::Paused {
                    job.state = JobLifecycleState::Queued;
                    if !self.queue_order.iter().any(|x| x == &id) {
                        self.queue_order.push_back(id);
                    }
                    count += 1;
                }
            }
        }
        count
    }
}

struct Registry {
    next_handle: u64,
    instances: HashMap<u64, SchedulerInstance>,
}

static REGISTRY: OnceLock<Mutex<Registry>> = OnceLock::new();

fn registry() -> &'static Mutex<Registry> {
    REGISTRY.get_or_init(|| {
        Mutex::new(Registry {
            next_handle: 1,
            instances: HashMap::new(),
        })
    })
}

fn cstr_to_string(ptr: *const c_char) -> Option<String> {
    if ptr.is_null() {
        return None;
    }
    unsafe { CStr::from_ptr(ptr) }
        .to_str()
        .ok()
        .map(|s| s.to_string())
}

#[no_mangle]
pub extern "C" fn v2a_scheduler_create(max_concurrency: i32, profile_code: i32) -> u64 {
    catch_unwind(|| {
        let mut guard = registry().lock().unwrap();
        let h = guard.next_handle;
        guard.next_handle = guard.next_handle.wrapping_add(1).max(1);
        guard
            .instances
            .insert(h, SchedulerInstance::new(max_concurrency, profile_code));
        h
    })
    .unwrap_or(0)
}

#[no_mangle]
pub extern "C" fn v2a_scheduler_destroy(handle: u64) {
    let _ = catch_unwind(|| {
        if let Ok(mut guard) = registry().lock() {
            guard.instances.remove(&handle);
        }
    });
}

#[no_mangle]
pub extern "C" fn v2a_scheduler_set_limits(
    handle: u64,
    max_concurrency: i32,
    profile_code: i32,
    thermal_level: i32,
) -> i32 {
    catch_unwind(|| {
        let mut guard = registry().lock().unwrap();
        if let Some(inst) = guard.instances.get_mut(&handle) {
            inst.max_concurrency = max_concurrency.clamp(1, 4);
            inst.profile_code = profile_code.clamp(0, 2);
            inst.thermal_level = thermal_level.clamp(0, 4);
            return inst.effective_concurrency();
        }
        0
    })
    .unwrap_or(0)
}

#[no_mangle]
pub extern "C" fn v2a_scheduler_enqueue(
    handle: u64,
    job_id_ptr: *const c_char,
    priority: i32,
    size_bytes: u64,
) -> i32 {
    catch_unwind(|| {
        let id = match cstr_to_string(job_id_ptr) {
            Some(s) if !s.is_empty() => s,
            _ => return 0,
        };
        let mut guard = registry().lock().unwrap();
        if let Some(inst) = guard.instances.get_mut(&handle) {
            return inst.enqueue(id, priority, size_bytes);
        }
        0
    })
    .unwrap_or(0)
}

#[no_mangle]
pub extern "C" fn v2a_scheduler_next_runnable(
    handle: u64,
    out_buf: *mut c_char,
    out_cap: i32,
) -> i32 {
    catch_unwind(|| {
        if out_buf.is_null() || out_cap <= 1 {
            return 0;
        }
        let mut guard = registry().lock().unwrap();
        let next = match guard.instances.get_mut(&handle) {
            Some(inst) => inst.next_runnable(),
            None => return 0,
        };
        if let Some(id) = next {
            if let Ok(cstr) = CString::new(id) {
                let bytes = cstr.as_bytes_with_nul();
                if bytes.len() <= out_cap as usize {
                    unsafe {
                        std::ptr::copy_nonoverlapping(
                            bytes.as_ptr() as *const c_char,
                            out_buf,
                            bytes.len(),
                        );
                    }
                    return (bytes.len() - 1) as i32;
                }
            }
        }
        0
    })
    .unwrap_or(0)
}

#[no_mangle]
pub extern "C" fn v2a_scheduler_mark_state(
    handle: u64,
    job_id_ptr: *const c_char,
    state_code: i32,
) -> i32 {
    catch_unwind(|| {
        let id = match cstr_to_string(job_id_ptr) {
            Some(s) => s,
            None => return 0,
        };
        let state = match JobLifecycleState::from_code(state_code) {
            Some(st) => st,
            None => return 0,
        };
        let mut guard = registry().lock().unwrap();
        if let Some(inst) = guard.instances.get_mut(&handle) {
            return inst.mark_state(&id, state);
        }
        0
    })
    .unwrap_or(0)
}

#[no_mangle]
pub extern "C" fn v2a_scheduler_cancel_all(handle: u64) -> i32 {
    catch_unwind(|| {
        let mut guard = registry().lock().unwrap();
        guard
            .instances
            .get_mut(&handle)
            .map(|inst| inst.cancel_all())
            .unwrap_or(0)
    })
    .unwrap_or(0)
}

#[no_mangle]
pub extern "C" fn v2a_scheduler_pause_all(handle: u64) -> i32 {
    catch_unwind(|| {
        let mut guard = registry().lock().unwrap();
        guard
            .instances
            .get_mut(&handle)
            .map(|inst| inst.pause_all())
            .unwrap_or(0)
    })
    .unwrap_or(0)
}

#[no_mangle]
pub extern "C" fn v2a_scheduler_resume_all(handle: u64) -> i32 {
    catch_unwind(|| {
        let mut guard = registry().lock().unwrap();
        guard
            .instances
            .get_mut(&handle)
            .map(|inst| inst.resume_all())
            .unwrap_or(0)
    })
    .unwrap_or(0)
}

#[no_mangle]
pub extern "C" fn v2a_scheduler_active_count(handle: u64) -> i32 {
    catch_unwind(|| {
        let guard = registry().lock().unwrap();
        guard
            .instances
            .get(&handle)
            .map(|inst| inst.active_count())
            .unwrap_or(0)
    })
    .unwrap_or(0)
}

#[no_mangle]
pub extern "C" fn v2a_compute_resource_policy(
    total_ram_mb: u64,
    avail_ram_mb: u64,
    thermal_code: i32,
    requested_profile: i32, // -1=auto, 0=low, 1=balanced, 2=performance
) -> ResourcePolicy {
    catch_unwind(|| {
        let auto_code = if total_ram_mb > 0 && total_ram_mb <= 4500 {
            0
        } else if total_ram_mb > 0 && total_ram_mb <= 8500 {
            1
        } else {
            2
        };
        let mut profile = if requested_profile >= 0 && requested_profile <= 2 {
            requested_profile
        } else {
            auto_code
        };

        // Never allow Performance mode if available RAM is critically low or device is hot
        if (avail_ram_mb > 0 && avail_ram_mb < 1200) || thermal_code >= 2 {
            profile = profile.min(1);
        }
        if (avail_ram_mb > 0 && avail_ram_mb < 700) || thermal_code >= 3 {
            profile = 0;
        }

        match profile {
            0 => ResourcePolicy {
                profile_code: 0,
                max_concurrency: 1,
                buffer_size_kb: 64,
                allow_ai_enhancement: if avail_ram_mb >= 600 || avail_ram_mb == 0 { 1 } else { 0 },
                max_thumbnail_cache: 40,
                enable_waveform_cache: 0,
            },
            1 => ResourcePolicy {
                profile_code: 1,
                max_concurrency: if thermal_code >= 2 { 1 } else { 2 },
                buffer_size_kb: 192,
                allow_ai_enhancement: 1,
                max_thumbnail_cache: 150,
                enable_waveform_cache: 1,
            },
            _ => ResourcePolicy {
                profile_code: 2,
                max_concurrency: if thermal_code >= 1 { 2 } else { 3 },
                buffer_size_kb: 384,
                allow_ai_enhancement: 1,
                max_thumbnail_cache: 300,
                enable_waveform_cache: 1,
            },
        }
    })
    .unwrap_or(ResourcePolicy {
        profile_code: 0,
        max_concurrency: 1,
        buffer_size_kb: 64,
        allow_ai_enhancement: 1,
        max_thumbnail_cache: 40,
        enable_waveform_cache: 0,
    })
}

/// Estimates output audio size in bytes based on duration, target bitrate/sample-rate, and format:
/// format_code: 0=mp3, 1=aac, 2=m4a, 3=wav, 4=flac, 5=ogg, 6=opus, 7=aiff
#[no_mangle]
pub extern "C" fn v2a_estimate_output_bytes(
    duration_ms: u64,
    bitrate_kbps: u32,
    sample_rate: u32,
    channels: u32,
    format_code: i32,
) -> u64 {
    catch_unwind(|| {
        if duration_ms == 0 {
            return 0;
        }
        let secs = duration_ms as f64 / 1000.0;
        let ch = channels.clamp(1, 8) as f64;
        let sr = if sample_rate > 0 { sample_rate } else { 44100 } as f64;

        match format_code {
            // Uncompressed 16-bit PCM (WAV / AIFF)
            3 | 7 => (secs * sr * ch * 2.0) as u64 + 44,
            // FLAC (~58% of 16-bit PCM typical ratio)
            4 => ((secs * sr * ch * 2.0) * 0.58) as u64 + 8192,
            // Lossy formats (MP3, AAC, M4A, OGG, Opus)
            _ => {
                let kbps = bitrate_kbps.clamp(32, 512) as f64;
                ((secs * kbps * 1000.0) / 8.0) as u64 + 4096
            }
        }
    })
    .unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn scheduler_lifecycle_and_concurrency_cap() {
        let h = v2a_scheduler_create(4, 1); // Balanced caps at 2
        assert!(h > 0);
        let j1 = CString::new("job_1").unwrap();
        let j2 = CString::new("job_2").unwrap();
        let j3 = CString::new("job_3").unwrap();
        assert_eq!(v2a_scheduler_enqueue(h, j1.as_ptr(), 1, 5_000_000), 1);
        assert_eq!(v2a_scheduler_enqueue(h, j2.as_ptr(), 2, 10_000_000), 1);
        assert_eq!(v2a_scheduler_enqueue(h, j3.as_ptr(), 1, 1_000_000), 1);
        assert_eq!(v2a_scheduler_active_count(h), 3);

        let mut buf = [0 as c_char; 64];
        let len1 = v2a_scheduler_next_runnable(h, buf.as_mut_ptr(), 64);
        assert!(len1 > 0);
        let next1 = unsafe { CStr::from_ptr(buf.as_ptr()) }.to_str().unwrap();
        assert_eq!(next1, "job_2"); // Highest priority first

        let len2 = v2a_scheduler_next_runnable(h, buf.as_mut_ptr(), 64);
        assert!(len2 > 0);
        // Balanced concurrency cap is 2; 3rd job must wait
        let len3 = v2a_scheduler_next_runnable(h, buf.as_mut_ptr(), 64);
        assert_eq!(len3, 0);

        // Complete job_2 -> frees slot for job_3 (smaller size than job_1? j1 already queued, j3 smaller!)
        assert_eq!(v2a_scheduler_mark_state(h, j2.as_ptr(), 3), 1);
        let len3_after = v2a_scheduler_next_runnable(h, buf.as_mut_ptr(), 64);
        assert!(len3_after > 0);

        assert_eq!(v2a_scheduler_cancel_all(h), 2);
        assert_eq!(v2a_scheduler_active_count(h), 0);
        v2a_scheduler_destroy(h);
    }

    #[test]
    fn adaptive_resource_policy_respects_4gb_8gb_and_thermals() {
        let low = v2a_compute_resource_policy(4096, 1500, 0, -1);
        assert_eq!(low.profile_code, 0);
        assert_eq!(low.max_concurrency, 1);

        let balanced = v2a_compute_resource_policy(8192, 3500, 0, -1);
        assert_eq!(balanced.profile_code, 1);
        assert_eq!(balanced.max_concurrency, 2);

        // Severe thermal forces concurrency down to 1
        let hot = v2a_compute_resource_policy(12288, 6000, 3, 2);
        assert_eq!(hot.profile_code, 0);
        assert_eq!(hot.max_concurrency, 1);
    }

    #[test]
    fn output_size_estimation_is_realistic() {
        // 60s @ 192kbps MP3 ~ 1.44 MB
        let mp3 = v2a_estimate_output_bytes(60_000, 192, 44100, 2, 0);
        assert!(mp3 > 1_400_000 && mp3 < 1_500_000);
        // 60s 48kHz stereo WAV ~ 11.52 MB
        let wav = v2a_estimate_output_bytes(60_000, 0, 48000, 2, 3);
        assert!(wav > 11_500_000 && wav < 11_600_000);
    }
}
