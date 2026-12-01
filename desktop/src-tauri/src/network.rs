use std::net::{Ipv4Addr, UdpSocket};

#[derive(PartialEq, Eq)]
pub struct Snapshot {
    source: Option<Ipv4Addr>,
    #[cfg(target_os = "linux")]
    routes: Vec<String>,
    #[cfg(target_os = "windows")]
    routes: [Option<[u32; 5]>; 2],
    #[cfg(target_os = "windows")]
    proxy: Option<(String, String)>,
}

pub fn current() -> Snapshot {
    // UDP connect selects a local route without sending a packet.
    let source = UdpSocket::bind("0.0.0.0:0")
        .and_then(|socket| {
            socket.connect("192.0.2.1:9")?;
            socket.local_addr()
        })
        .ok()
        .and_then(|address| match address.ip() {
            std::net::IpAddr::V4(ip) => Some(ip),
            _ => None,
        });
    Snapshot {
        source,
        #[cfg(target_os = "linux")]
        routes: std::fs::read_to_string("/proc/net/route")
            .map(|text| linux_routes(&text))
            .unwrap_or_default(),
        #[cfg(target_os = "windows")]
        routes: [
            windows::best_route([192, 0, 2, 1]),
            windows::best_route([100, 127, 255, 254]),
        ],
        #[cfg(target_os = "windows")]
        proxy: windows::proxy(),
    }
}

#[cfg(any(target_os = "linux", test))]
fn linux_routes(text: &str) -> Vec<String> {
    let mut routes: Vec<_> = text
        .lines()
        .skip(1)
        .filter_map(|line| {
            let fields: Vec<_> = line.split_ascii_whitespace().collect();
            // RefCnt and Use can change even when the route is unchanged.
            let [interface, destination, gateway, flags, _, _, metric, mask] = fields.get(..8)?
            else {
                return None;
            };
            Some([*interface, *destination, *gateway, *flags, *metric, *mask].join(" "))
        })
        .collect();
    routes.sort_unstable();
    routes.dedup();
    routes
}

#[cfg(target_os = "windows")]
mod windows {
    use std::mem::MaybeUninit;
    use windows_sys::Win32::NetworkManagement::IpHelper::{GetBestRoute, MIB_IPFORWARDROW};
    use winreg::{enums::HKEY_CURRENT_USER, RegKey};

    pub(super) fn proxy() -> Option<(String, String)> {
        let settings = RegKey::predef(HKEY_CURRENT_USER)
            .open_subkey(r"Software\Microsoft\Windows\CurrentVersion\Internet Settings")
            .ok()?;
        (settings.get_value::<u32, _>("ProxyEnable").unwrap_or(0) != 0).then(|| {
            (
                settings.get_value("ProxyServer").unwrap_or_default(),
                settings.get_value("ProxyOverride").unwrap_or_default(),
            )
        })
    }

    pub(super) fn best_route(destination: [u8; 4]) -> Option<[u32; 5]> {
        let mut row = MaybeUninit::<MIB_IPFORWARDROW>::uninit();
        // The destination is in network byte order. A zero source lets Windows choose an interface.
        let status = unsafe { GetBestRoute(u32::from_ne_bytes(destination), 0, row.as_mut_ptr()) };
        if status != 0 {
            return None;
        }
        // A successful GetBestRoute initializes the row.
        let row = unsafe { row.assume_init() };
        Some([
            row.dwForwardDest,
            row.dwForwardMask,
            row.dwForwardNextHop,
            row.dwForwardIfIndex,
            row.dwForwardMetric1,
        ])
    }
}

#[cfg(test)]
mod tests {
    use super::linux_routes;

    #[test]
    fn linux_ignores_route_counters_but_detects_default_and_tunnel_changes() {
        let header = "Iface Destination Gateway Flags RefCnt Use Metric Mask\n";
        let wifi = "wlan0 00000000 0100000A 0003 0 2 600 00000000\n";
        let vpn = "tun0 00000000 00000000 0001 0 0 0 00000080\n";
        let original = linux_routes(&format!("{header}{wifi}{vpn}"));
        let counters = wifi.replace("0 2 600", "1 42 600");
        assert!(original == linux_routes(&format!("{header}{vpn}{counters}")));
        assert!(original != linux_routes(&format!("{header}{wifi}")));
        let new_gateway = wifi.replace("0100000A", "0200000A");
        assert!(original != linux_routes(&format!("{header}{new_gateway}{vpn}")));
    }
}
