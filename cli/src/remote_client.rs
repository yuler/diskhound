use std::net::TcpStream;
use std::time::Duration;

use serde::de::DeserializeOwned;
use serde::{Deserialize, Serialize};
use thiserror::Error;
use tungstenite::client::IntoClientRequest;
use tungstenite::http::header::{HeaderValue, AUTHORIZATION};
use tungstenite::http::Request;
use tungstenite::stream::MaybeTlsStream;
use tungstenite::WebSocket;
use url::Url;

use crate::remote_models::{
    CreateJoinTokenResponse, CreateVaultResponse, DeviceRole, RelayPushNotificationBody,
    RevokeDeviceResponse, VaultStateResponse,
};

#[derive(Debug, Error)]
pub enum RemoteClientError {
    #[error("invalid relay URL: {0}")]
    InvalidRelayUrl(String),
    #[error("relay HTTP {status}: {message}")]
    Http { status: u16, message: String },
    #[error("transport error: {0}")]
    Transport(String),
    #[error("JSON error: {0}")]
    Json(String),
    #[error("WebSocket error: {0}")]
    WebSocket(String),
}

#[derive(Clone)]
pub struct RemoteSyncClient {
    agent: ureq::Agent,
}

impl Default for RemoteSyncClient {
    fn default() -> Self {
        Self::new()
    }
}

impl RemoteSyncClient {
    pub fn new() -> Self {
        let agent = ureq::AgentBuilder::new()
            .timeout_connect(Duration::from_secs(10))
            .timeout(Duration::from_secs(20))
            .build();
        Self { agent }
    }

    pub fn normalize_base_url(raw: &str) -> Result<String, RemoteClientError> {
        let trimmed = raw.trim();
        let parsed =
            Url::parse(trimmed).map_err(|_| RemoteClientError::InvalidRelayUrl(raw.to_string()))?;
        let scheme = parsed.scheme();
        if (scheme != "https" && scheme != "http") || parsed.host_str().is_none_or(|h| h.is_empty())
        {
            return Err(RemoteClientError::InvalidRelayUrl(raw.to_string()));
        }
        let s = parsed.as_str().trim_end_matches('/').to_string();
        Ok(s)
    }

    pub fn build_ws_request(
        relay_url: &str,
        relay_token: &str,
    ) -> Result<Request<()>, RemoteClientError> {
        let base = Self::normalize_base_url(relay_url)?;
        let mut parsed = Url::parse(&base)
            .map_err(|_| RemoteClientError::InvalidRelayUrl(relay_url.to_string()))?;
        let ws_scheme = match parsed.scheme() {
            "https" => "wss",
            "http" => "ws",
            _ => return Err(RemoteClientError::InvalidRelayUrl(relay_url.to_string())),
        };
        parsed
            .set_scheme(ws_scheme)
            .map_err(|_| RemoteClientError::InvalidRelayUrl(relay_url.to_string()))?;
        let trimmed_path = parsed.path().trim_end_matches('/');
        let new_path = format!("{trimmed_path}/v1/ws");
        parsed.set_path(&new_path);

        let mut req = parsed
            .as_str()
            .into_client_request()
            .map_err(|e| RemoteClientError::WebSocket(e.to_string()))?;
        let auth_val = HeaderValue::from_str(&format!("Bearer {relay_token}"))
            .map_err(|e| RemoteClientError::WebSocket(e.to_string()))?;
        req.headers_mut().insert(AUTHORIZATION, auth_val);
        Ok(req)
    }

    pub fn connect_ws(
        &self,
        relay_url: &str,
        relay_token: &str,
    ) -> Result<WebSocket<MaybeTlsStream<TcpStream>>, RemoteClientError> {
        let req = Self::build_ws_request(relay_url, relay_token)?;
        let (socket, _resp) =
            tungstenite::connect(req).map_err(|e| RemoteClientError::WebSocket(e.to_string()))?;
        Ok(socket)
    }

    pub fn create_vault(
        &self,
        relay_url: &str,
        vault_id: &str,
        device_id: &str,
        sign_pub: &str,
        always_on: bool,
    ) -> Result<CreateVaultResponse, RemoteClientError> {
        #[derive(Serialize)]
        #[serde(rename_all = "camelCase")]
        struct Body<'a> {
            vault_id: &'a str,
            device_id: &'a str,
            role: DeviceRole,
            sign_pub: &'a str,
            always_on: bool,
        }
        self.request_json(
            relay_url,
            "/v1/vaults",
            "POST",
            None,
            Some(&Body {
                vault_id,
                device_id,
                role: DeviceRole::Host,
                sign_pub,
                always_on,
            }),
        )
    }

    pub fn create_join_token(
        &self,
        relay_url: &str,
        vault_id: &str,
        relay_token: &str,
        ttl_seconds: u32,
    ) -> Result<CreateJoinTokenResponse, RemoteClientError> {
        #[derive(Serialize)]
        #[serde(rename_all = "camelCase")]
        struct Body {
            ttl_seconds: u32,
        }
        self.request_json(
            relay_url,
            &format!("/v1/vaults/{vault_id}/join-tokens"),
            "POST",
            Some(relay_token),
            Some(&Body { ttl_seconds }),
        )
    }

    pub fn register_device(
        &self,
        relay_url: &str,
        vault_id: &str,
        join_token: &str,
        device_id: &str,
        sign_pub: &str,
        always_on: bool,
    ) -> Result<CreateVaultResponse, RemoteClientError> {
        #[derive(Serialize)]
        #[serde(rename_all = "camelCase")]
        struct Body<'a> {
            join_token: &'a str,
            device_id: &'a str,
            role: DeviceRole,
            sign_pub: &'a str,
            always_on: bool,
        }
        self.request_json(
            relay_url,
            &format!("/v1/vaults/{vault_id}/devices"),
            "POST",
            None,
            Some(&Body {
                join_token,
                device_id,
                role: DeviceRole::Host,
                sign_pub,
                always_on,
            }),
        )
    }

    pub fn revoke_device(
        &self,
        relay_url: &str,
        device_id: &str,
        relay_token: &str,
    ) -> Result<RevokeDeviceResponse, RemoteClientError> {
        self.request_json::<(), _>(
            relay_url,
            &format!("/v1/devices/{device_id}"),
            "DELETE",
            Some(relay_token),
            None,
        )
    }

    pub fn fetch_vault_state(
        &self,
        relay_url: &str,
        vault_id: &str,
        relay_token: &str,
    ) -> Result<VaultStateResponse, RemoteClientError> {
        self.request_json::<(), _>(
            relay_url,
            &format!("/v1/vaults/{vault_id}/state"),
            "GET",
            Some(relay_token),
            None,
        )
    }

    pub fn upsert_telemetry(
        &self,
        relay_url: &str,
        device_id: &str,
        relay_token: &str,
        snapshot_blob: &str,
        bundle_blob: Option<&str>,
        always_on: bool,
    ) -> Result<String, RemoteClientError> {
        #[derive(Serialize)]
        #[serde(rename_all = "camelCase")]
        struct Body<'a> {
            snapshot_blob: &'a str,
            bundle_blob: Option<&'a str>,
            always_on: bool,
        }
        #[derive(Deserialize)]
        #[serde(rename_all = "camelCase")]
        struct Resp {
            updated_at: String,
        }
        let resp: Resp = self.request_json(
            relay_url,
            &format!("/v1/hosts/{device_id}/telemetry"),
            "PUT",
            Some(relay_token),
            Some(&Body {
                snapshot_blob,
                bundle_blob,
                always_on,
            }),
        )?;
        Ok(resp.updated_at)
    }

    #[allow(clippy::too_many_arguments)]
    pub fn post_event(
        &self,
        relay_url: &str,
        device_id: &str,
        relay_token: &str,
        event_id: &str,
        event_blob: &str,
        created_at: &str,
        push: Option<&RelayPushNotificationBody>,
    ) -> Result<String, RemoteClientError> {
        #[derive(Serialize)]
        #[serde(rename_all = "camelCase")]
        struct Body<'a> {
            event_id: &'a str,
            event_blob: &'a str,
            created_at: &'a str,
            #[serde(skip_serializing_if = "Option::is_none")]
            push: Option<&'a RelayPushNotificationBody>,
        }
        #[derive(Deserialize)]
        #[serde(rename_all = "camelCase")]
        struct Resp {
            event_id: String,
        }
        let resp: Resp = self.request_json(
            relay_url,
            &format!("/v1/hosts/{device_id}/events"),
            "POST",
            Some(relay_token),
            Some(&Body {
                event_id,
                event_blob,
                created_at,
                push,
            }),
        )?;
        Ok(resp.event_id)
    }

    fn request_json<Req: Serialize, Resp: DeserializeOwned>(
        &self,
        base_url: &str,
        path: &str,
        method: &str,
        bearer_token: Option<&str>,
        body: Option<&Req>,
    ) -> Result<Resp, RemoteClientError> {
        let base = Self::normalize_base_url(base_url)?;
        let url = format!("{base}{path}");
        let mut req = self
            .agent
            .request(method, &url)
            .set("Accept", "application/json");
        if let Some(token) = bearer_token {
            req = req.set("Authorization", &format!("Bearer {token}"));
        }

        let response = if let Some(payload) = body {
            let body_bytes =
                serde_json::to_vec(payload).map_err(|e| RemoteClientError::Json(e.to_string()))?;
            req.set("Content-Type", "application/json")
                .send_bytes(&body_bytes)
        } else {
            req.call()
        };

        match response {
            Ok(resp) => {
                let text = resp
                    .into_string()
                    .map_err(|e| RemoteClientError::Transport(e.to_string()))?;
                serde_json::from_str(&text).map_err(|e| RemoteClientError::Json(e.to_string()))
            }
            Err(ureq::Error::Status(code, resp)) => {
                let message = resp
                    .into_string()
                    .unwrap_or_else(|_| format!("HTTP {code}"));
                Err(RemoteClientError::Http {
                    status: code,
                    message,
                })
            }
            Err(ureq::Error::Transport(err)) => Err(RemoteClientError::Transport(err.to_string())),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn builds_ws_request_with_bearer_header() {
        let req =
            RemoteSyncClient::build_ws_request("https://relay.diskhound.yuler.dev/", "tok_123")
                .unwrap();
        assert_eq!(
            req.uri().to_string(),
            "wss://relay.diskhound.yuler.dev/v1/ws"
        );
        assert_eq!(
            req.headers().get(AUTHORIZATION).unwrap().to_str().unwrap(),
            "Bearer tok_123"
        );

        let http_req =
            RemoteSyncClient::build_ws_request("http://127.0.0.1:8787/custom", "tok_456").unwrap();
        assert_eq!(
            http_req.uri().to_string(),
            "ws://127.0.0.1:8787/custom/v1/ws"
        );
    }
}
