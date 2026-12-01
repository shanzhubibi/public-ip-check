use reqwest::{Client, StatusCode, Url};
use serde::Deserialize;
use std::{future::Future, net::Ipv4Addr, time::Duration};

const PRIMARY: &str = "https://api.ipify.org/";
const FALLBACK: &str = "https://ipv4.icanhazip.com/";

#[derive(Clone, Debug, serde::Serialize)]
pub struct Location {
    pub country_code: String,
    pub detail: String,
}

pub fn parse_ipv4(bytes: &[u8]) -> Option<Ipv4Addr> {
    if bytes.len() > 64 {
        return None;
    }
    std::str::from_utf8(bytes).ok()?.trim().parse().ok()
}

fn parse_location(bytes: &[u8], address: Ipv4Addr) -> Option<Location> {
    #[derive(Deserialize)]
    struct Response {
        ip: Ipv4Addr,
        country_code: String,
        country: Option<String>,
        city: Option<String>,
        region: Option<String>,
    }
    let location: Response = serde_json::from_slice(bytes).ok()?;
    if location.ip != address
        || location.country_code.len() != 2
        || !location
            .country_code
            .bytes()
            .all(|b| b.is_ascii_uppercase())
        || location.country_code == "XX"
    {
        return None;
    }
    let clean = |input: String| -> Option<String> {
        let name: String = input
            .chars()
            .filter(|ch| !ch.is_control())
            .take(70)
            .collect();
        let name = name.trim();
        (!name.is_empty()).then(|| name.to_owned())
    };
    let country = location
        .country
        .and_then(clean)
        .unwrap_or_else(|| location.country_code.clone());
    let area = [location.city, location.region]
        .into_iter()
        .flatten()
        .filter_map(clean)
        .find(|name| !name.eq_ignore_ascii_case(&country));
    let detail = area.map_or_else(|| country.clone(), |area| format!("{country} · {area}"));
    Some(Location {
        country_code: location.country_code,
        detail,
    })
}

fn client() -> Result<Client, reqwest::Error> {
    Client::builder()
        .https_only(true)
        .redirect(reqwest::redirect::Policy::none())
        .timeout(Duration::from_secs(8))
        .build()
}

async fn body(client: &Client, url: Url, limit: usize, timeout: u64) -> Option<Vec<u8>> {
    let mut response = client
        .get(url)
        .timeout(Duration::from_secs(timeout))
        .send()
        .await
        .ok()?;
    if response.status() != StatusCode::OK {
        return None;
    }
    let mut bytes = Vec::new();
    while let Some(chunk) = response.chunk().await.ok()? {
        if chunk.len() > limit - bytes.len() {
            return None;
        }
        bytes.extend(chunk);
    }
    Some(bytes)
}

pub async fn address() -> Option<Ipv4Addr> {
    // Re-read system proxy settings and use a fresh connection pool for each lookup.
    let client = client().ok()?;
    let client = &client;
    address_with(
        |url, timeout| async move { body(client, Url::parse(url).ok()?, 64, timeout).await },
    )
    .await
}

async fn address_with<F, Request>(mut fetch: F) -> Option<Ipv4Addr>
where
    F: FnMut(&'static str, u64) -> Request,
    Request: Future<Output = Option<Vec<u8>>>,
{
    if let Some(address) = fetch(PRIMARY, 8).await.and_then(|bytes| parse_ipv4(&bytes)) {
        return Some(address);
    }
    parse_ipv4(&fetch(FALLBACK, 4).await?)
}

pub async fn location(address: Ipv4Addr) -> Option<Location> {
    let client = client().ok()?;
    let url = Url::parse(&format!("https://get.geojs.io/v1/ip/geo/{address}.json")).ok()?;
    parse_location(&body(&client, url, 16_384, 8).await?, address)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn automatic_fallback_uses_only_valid_ipv4() {
        use std::future::ready;
        let valid = b"203.0.113.24".to_vec();
        let ipv6 = b"2001:db8::1".to_vec();
        for (primary, backup, expected, uses_backup) in [
            (
                Some(valid.clone()),
                None,
                Some(Ipv4Addr::new(203, 0, 113, 24)),
                false,
            ),
            (
                None,
                Some(valid.clone()),
                Some(Ipv4Addr::new(203, 0, 113, 24)),
                true,
            ),
            (
                Some(ipv6.clone()),
                Some(valid),
                Some(Ipv4Addr::new(203, 0, 113, 24)),
                true,
            ),
            (None, Some(ipv6), None, true),
            (None, None, None, true),
        ] {
            let mut responses = [primary, backup].into_iter();
            let mut requests = Vec::new();
            let address = tauri::async_runtime::block_on(address_with(|host, timeout| {
                requests.push((host, timeout));
                ready(responses.next().unwrap())
            }));
            assert_eq!(address, expected);
            assert_eq!(requests[0], (PRIMARY, 8));
            assert_eq!(requests.get(1), uses_backup.then_some(&(FALLBACK, 4)));
            assert_eq!(requests.len(), if uses_backup { 2 } else { 1 });
        }
    }

    #[test]
    fn shared_fixtures() {
        let data: serde_json::Value =
            serde_json::from_str(include_str!("../../../tests/fixtures/lookup.json")).unwrap();
        for row in data["ipv4"].as_array().unwrap() {
            let value =
                parse_ipv4(row["input"].as_str().unwrap().as_bytes()).map(|ip| ip.to_string());
            assert_eq!(value.as_deref(), row["expected"].as_str());
        }
        for row in data["location"].as_array().unwrap() {
            let bytes = serde_json::to_vec(&row["response"]).unwrap();
            let location =
                parse_location(&bytes, row["address"].as_str().unwrap().parse().unwrap());
            assert_eq!(
                location.as_ref().map(|item| item.country_code.as_str()),
                row["expected"].as_str()
            );
        }
    }
}
