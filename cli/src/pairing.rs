use std::collections::HashMap;

use qrcode::{Color, QrCode};
use url::Url;

use crate::crypto::{CryptoError, VaultKey};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PairingPayload {
    pub version: u32,
    pub relay_url: String,
    pub vault_key: VaultKey,
    pub join_token: String,
}

impl PairingPayload {
    pub const SCHEME: &'static str = "diskhound";
    pub const HOST: &'static str = "pair";
    pub const SUPPORTED_VERSION: u32 = 1;

    pub fn new(
        relay_url: impl Into<String>,
        vault_key: VaultKey,
        join_token: impl Into<String>,
    ) -> Result<Self, CryptoError> {
        let relay_url = relay_url.into();
        let join_token = join_token.into();
        validate_relay_url(&relay_url)?;
        validate_join_token(&join_token)?;
        Ok(Self {
            version: Self::SUPPORTED_VERSION,
            relay_url,
            vault_key,
            join_token,
        })
    }

    pub fn encode_uri(&self) -> String {
        format!(
            "{}://{}?v={}&relay={}&k={}&t={}",
            Self::SCHEME,
            Self::HOST,
            self.version,
            encode_query_value(&self.relay_url),
            self.vault_key.to_base64url(),
            encode_query_value(&self.join_token),
        )
    }

    pub fn decode_uri(uri_str: &str) -> Result<Self, CryptoError> {
        let trimmed = uri_str.trim();
        let parsed =
            Url::parse(trimmed).map_err(|_| CryptoError::PairingUri("invalid URI".to_string()))?;

        if !parsed.scheme().eq_ignore_ascii_case(Self::SCHEME) {
            return Err(CryptoError::PairingUri(format!(
                "invalid scheme: {}",
                parsed.scheme()
            )));
        }
        let host = parsed.host_str().unwrap_or("");
        if !host.eq_ignore_ascii_case(Self::HOST) {
            return Err(CryptoError::PairingUri(format!("invalid host: {host}")));
        }

        let params: HashMap<String, String> = parsed
            .query_pairs()
            .map(|(k, v)| (k.into_owned(), v.into_owned()))
            .collect();

        let required = |name: &str| -> Result<String, CryptoError> {
            params
                .get(name)
                .filter(|v| !v.is_empty())
                .cloned()
                .ok_or_else(|| CryptoError::PairingUri(format!("missing parameter: {name}")))
        };

        let version_raw = required("v")?;
        let version: u32 = version_raw
            .parse()
            .map_err(|_| CryptoError::PairingUri(format!("unsupported version: {version_raw}")))?;
        if version != Self::SUPPORTED_VERSION {
            return Err(CryptoError::PairingUri(format!(
                "unsupported version: {version_raw}"
            )));
        }

        let relay_url = required("relay")?;
        validate_relay_url(&relay_url)?;

        let key_raw = required("k")?;
        let vault_key = VaultKey::from_base64url(&key_raw)
            .map_err(|_| CryptoError::PairingUri("invalid vault key".to_string()))?;

        let join_token = required("t")?;
        validate_join_token(&join_token)?;

        Ok(Self {
            version,
            relay_url,
            vault_key,
            join_token,
        })
    }
}

fn validate_relay_url(raw: &str) -> Result<(), CryptoError> {
    let url = Url::parse(raw)
        .map_err(|_| CryptoError::PairingUri(format!("invalid relay URL: {raw}")))?;
    let scheme = url.scheme();
    if (scheme != "https" && scheme != "http") || url.host_str().is_none_or(|h| h.is_empty()) {
        return Err(CryptoError::PairingUri(format!("invalid relay URL: {raw}")));
    }
    Ok(())
}

fn validate_join_token(token: &str) -> Result<(), CryptoError> {
    if token.is_empty() || token.chars().any(|c| c.is_whitespace()) {
        return Err(CryptoError::PairingUri("invalid join token".to_string()));
    }
    Ok(())
}

/// Percent-encodes a query item value matching Swift `URLComponents.queryItems`
/// (leaves `:` and `/` unescaped so `relay=https://...` matches Swift byte-for-byte).
fn encode_query_value(value: &str) -> String {
    let mut out = String::with_capacity(value.len());
    for byte in value.bytes() {
        let safe =
            byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'.' | b'_' | b'~' | b':' | b'/');
        if safe {
            out.push(byte as char);
        } else {
            out.push_str(&format!("%{:02X}", byte));
        }
    }
    out
}

/// Renders a compact Unicode half-block QR code for terminal display.
pub fn render_qr_unicode(text: &str) -> Result<String, CryptoError> {
    let code = QrCode::new(text.as_bytes()).map_err(|e| CryptoError::QrCode(e.to_string()))?;
    let width = code.width();
    let quiet = 1usize;
    let total = width + 2 * quiet;

    let is_dark = |x: usize, y: usize| -> bool {
        if x < quiet || y < quiet || x >= width + quiet || y >= width + quiet {
            return false;
        }
        code[(x - quiet, y - quiet)] == Color::Dark
    };

    let mut out = String::new();
    let mut y = 0;
    while y < total {
        for x in 0..total {
            let top = is_dark(x, y);
            let bottom = if y + 1 < total {
                is_dark(x, y + 1)
            } else {
                false
            };
            let ch = match (top, bottom) {
                (true, true) => '█',
                (true, false) => '▀',
                (false, true) => '▄',
                (false, false) => ' ',
            };
            out.push(ch);
        }
        out.push('\n');
        y += 2;
    }
    Ok(out)
}
