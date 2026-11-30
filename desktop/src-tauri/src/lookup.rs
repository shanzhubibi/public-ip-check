use reqwest::{Client, StatusCode, Url};
use serde::Deserialize;
use std::{net::Ipv4Addr, time::Duration};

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

pub fn client() -> Result<Client, reqwest::Error> {
    Client::builder()
        .https_only(true)
        .redirect(reqwest::redirect::Policy::none())
        .timeout(Duration::from_secs(8))
        .build()
}

async fn body(client: &Client, url: Url, limit: usize) -> Option<Vec<u8>> {
    let mut response = client.get(url).send().await.ok()?;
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

pub async fn address(client: &Client) -> Option<Ipv4Addr> {
    let bytes = body(client, Url::parse("https://api.ipify.org/").ok()?, 64).await?;
    parse_ipv4(&bytes)
}

pub async fn location(client: &Client, address: Ipv4Addr) -> Option<Location> {
    let url = Url::parse(&format!("https://get.geojs.io/v1/ip/geo/{address}.json")).ok()?;
    parse_location(&body(client, url, 16_384).await?, address)
}

#[cfg(test)]
mod tests {
    use super::*;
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
