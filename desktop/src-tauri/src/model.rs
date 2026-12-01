use crate::lookup::Location;
use serde::{Deserialize, Serialize};
use std::{
    net::Ipv4Addr,
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

#[derive(Clone, Copy, Deserialize, Serialize)]
#[serde(default, deny_unknown_fields)]
pub struct Preferences {
    pub interval: u64,
    pub hidden: bool,
    pub location_enabled: bool,
}

impl Default for Preferences {
    fn default() -> Self {
        Self {
            interval: 60,
            hidden: false,
            location_enabled: false,
        }
    }
}

#[derive(Clone)]
struct Sample {
    address: Ipv4Addr,
    at: u64,
    location: Option<Location>,
}

pub struct Model {
    pub preferences: Preferences,
    pub due: Instant,
    searching: bool,
    refresh_generation: u64,
    pub refresh_task: Option<tauri::async_runtime::JoinHandle<()>>,
    can_retry_early: bool,
    stale: bool,
    current: Option<Sample>,
    change: Option<(Sample, Sample)>,
    pub geo_due: Instant,
    pub geo_generation: u64,
    pub geo_task: Option<tauri::async_runtime::JoinHandle<()>>,
}

#[derive(Serialize)]
pub struct SampleView {
    address: Option<String>,
    at: u64,
    location: Option<Location>,
}

#[derive(Serialize)]
pub struct Snapshot {
    preferences: Preferences,
    current: Option<SampleView>,
    change: Option<(SampleView, SampleView)>,
    searching: bool,
    locating: bool,
    stale: bool,
    autostart: Option<bool>,
}

impl Model {
    pub fn new(preferences: Preferences) -> Self {
        let now = Instant::now();
        Self {
            preferences,
            due: now,
            searching: false,
            refresh_generation: 0,
            refresh_task: None,
            can_retry_early: true,
            stale: false,
            current: None,
            change: None,
            geo_due: now,
            geo_generation: 0,
            geo_task: None,
        }
    }

    pub fn start(&mut self, force: bool) -> Option<u64> {
        if self.searching || (!force && Instant::now() < self.due) {
            return None;
        }
        self.searching = true;
        self.refresh_generation = self.refresh_generation.wrapping_add(1);
        Some(self.refresh_generation)
    }

    pub fn network_changed(&mut self) {
        self.refresh_generation = self.refresh_generation.wrapping_add(1);
        if let Some(task) = self.refresh_task.take() {
            task.abort();
        }
        self.searching = false;
        self.stale = self.current.is_some();
        self.can_retry_early = true;
        self.due = Instant::now();
        self.cancel_geo();
    }

    pub fn finish(&mut self, generation: u64, result: Option<Ipv4Addr>) -> bool {
        if generation != self.refresh_generation || !self.searching {
            return false;
        }
        self.refresh_task = None;
        self.searching = false;
        let interval = if result.is_none() && self.can_retry_early {
            self.can_retry_early = false;
            5
        } else {
            self.preferences.interval
        };
        self.due = Instant::now() + Duration::from_secs(interval);
        self.stale = result.is_none();
        let Some(address) = result else { return false };
        self.can_retry_early = true;
        let mut sample = Sample {
            address,
            at: SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap_or_default()
                .as_millis() as u64,
            location: None,
        };
        if let Some(previous) = &self.current {
            if previous.address == address {
                sample.location = previous.location.clone();
            } else {
                self.change = Some((previous.clone(), sample.clone()));
            }
        }
        if self.current.as_ref().map(|item| item.address) != Some(address) {
            self.cancel_geo();
        }
        self.current = Some(sample);
        true
    }

    fn cancel_geo(&mut self) {
        self.geo_generation = self.geo_generation.wrapping_add(1);
        if let Some(task) = self.geo_task.take() {
            task.abort();
        }
        self.geo_due = Instant::now();
    }

    pub fn set_preferences(&mut self, preferences: Preferences) {
        if self.preferences.interval != preferences.interval {
            self.due = Instant::now() + Duration::from_secs(preferences.interval);
        }
        if self.preferences.location_enabled != preferences.location_enabled {
            self.cancel_geo();
            if !preferences.location_enabled {
                if let Some(current) = &mut self.current {
                    current.location = None;
                }
                if let Some((before, after)) = &mut self.change {
                    before.location = None;
                    after.location = None;
                }
            }
        }
        self.preferences = preferences;
    }

    pub fn geo_address(&self) -> Option<Ipv4Addr> {
        if self.stale
            || !self.preferences.location_enabled
            || self.geo_task.is_some()
            || self.geo_due > Instant::now()
        {
            return None;
        }
        self.current.as_ref().map(|item| item.address)
    }

    pub fn finish_geo(&mut self, generation: u64, address: Ipv4Addr, location: Option<Location>) {
        if generation != self.geo_generation
            || !self.preferences.location_enabled
            || self.current.as_ref().map(|item| item.address) != Some(address)
        {
            return;
        }
        self.geo_task = None;
        self.geo_due =
            Instant::now() + Duration::from_secs(if location.is_some() { 3600 } else { 300 });
        if let Some(location) = location {
            if let Some(current) = &mut self.current {
                current.location = Some(location.clone());
            }
            if let Some((_, after)) = &mut self.change {
                if after.address == address {
                    after.location = Some(location);
                }
            }
        }
    }

    pub fn visible_address(&self) -> Option<String> {
        if self.preferences.hidden {
            return None;
        }
        self.current.as_ref().map(|item| item.address.to_string())
    }

    pub fn snapshot(&self, autostart: Option<bool>) -> Snapshot {
        let sanitize = |sample: &Sample| SampleView {
            address: (!self.preferences.hidden).then(|| sample.address.to_string()),
            at: sample.at,
            location: if self.preferences.location_enabled {
                sample.location.clone()
            } else {
                None
            },
        };
        Snapshot {
            preferences: self.preferences,
            current: self.current.as_ref().map(sanitize),
            change: self
                .change
                .as_ref()
                .map(|(before, after)| (sanitize(before), sanitize(after))),
            searching: self.searching,
            locating: self.geo_task.is_some(),
            stale: self.stale,
            autostart,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn refresh(model: &mut Model, result: Option<Ipv4Addr>) {
        let generation = model.start(true).unwrap();
        model.finish(generation, result);
    }

    #[test]
    fn route_change_invalidates_started_refresh_and_restarts_retry_budget() {
        let mut model = Model::new(Preferences::default());
        let first = "203.0.113.24".parse().unwrap();
        let second = "198.51.100.16".parse().unwrap();
        refresh(&mut model, Some(first));
        let old = model.start(true).unwrap();

        model.network_changed();
        assert!(model.stale);
        let current = model.start(false).unwrap();
        assert!(!model.finish(old, Some(first)));
        assert!(model.searching);
        assert!(!model.finish(current, None));
        assert_eq!(model.current.as_ref().unwrap().address, first);
        assert!(model.due <= Instant::now() + Duration::from_secs(5));

        refresh(&mut model, None);
        assert!(model.due > Instant::now() + Duration::from_secs(5));
        model.network_changed();
        let current = model.start(false).unwrap();
        assert!(model.finish(current, Some(second)));
        assert!(!model.stale);
        assert_eq!(model.current.as_ref().unwrap().address, second);
    }

    #[test]
    fn privacy_recovery_and_changes() {
        let mut model = Model::new(Preferences::default());
        let a = "203.0.113.24".parse().unwrap();
        let b = "198.51.100.16".parse().unwrap();
        let generation = model.start(false).unwrap();
        assert!(model.start(true).is_none());
        assert!(model.finish(generation, Some(a)));
        assert!(model.geo_address().is_none());
        model.set_preferences(Preferences {
            location_enabled: true,
            ..model.preferences
        });
        let token = model.geo_generation;
        assert_eq!(model.geo_address(), Some(a));
        model.finish_geo(
            token,
            a,
            Some(Location {
                country_code: "SG".into(),
                detail: "Singapore".into(),
            }),
        );
        refresh(&mut model, Some(b));
        refresh(&mut model, None);
        assert!(model.stale);
        assert_eq!(model.current.as_ref().unwrap().address, b);
        assert_eq!(model.change.as_ref().unwrap().0.address, a);
        refresh(&mut model, Some(b));
        assert!(!model.stale);
        assert_eq!(model.change.as_ref().unwrap().0.address, a);
        model.set_preferences(Preferences {
            hidden: true,
            location_enabled: false,
            ..model.preferences
        });
        model.finish_geo(
            token,
            a,
            Some(Location {
                country_code: "SG".into(),
                detail: "Singapore".into(),
            }),
        );
        let public = serde_json::to_string(&model.snapshot(Some(false))).unwrap();
        assert!(
            !public.contains("203.0.113.24")
                && !public.contains("198.51.100.16")
                && !public.contains("Singapore")
        );
        assert!(model.visible_address().is_none());
    }
}
