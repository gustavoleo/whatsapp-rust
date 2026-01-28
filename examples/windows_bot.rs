//! Windows-optimized WhatsApp bot example
//!
//! This example demonstrates a WhatsApp bot that is optimized for Windows:
//! - Uses the appropriate Windows data directory (%LOCALAPPDATA%)
//! - Handles Ctrl+C gracefully on Windows
//! - Supports Windows console colors
//!
//! # Build
//!
//! ```powershell
//! # On Windows with MSVC
//! $env:RUSTFLAGS="-C target-feature=+crt-static"
//! cargo build --release --example windows_bot --target x86_64-pc-windows-msvc
//!
//! # Cross-compile from Linux
//! RUSTFLAGS="-C target-feature=+crt-static" cargo build --release --example windows_bot --target x86_64-pc-windows-gnu
//! ```
//!
//! # Run
//!
//! ```powershell
//! .\target\x86_64-pc-windows-msvc\release\examples\windows_bot.exe
//! ```
//!
//! The bot will:
//! 1. Create a database in %LOCALAPPDATA%\whatsapp-rust\ (Windows) or ~/.local/share/whatsapp-rust/ (Linux/macOS)
//! 2. Display a QR code for pairing
//! 3. Respond to "ping" messages with "pong"

use chrono::Local;
use log::{error, info};
use std::path::PathBuf;
use std::sync::Arc;
use wacore::proto_helpers::MessageExt;
use wacore::types::events::Event;
use waproto::whatsapp as wa;
use whatsapp_rust::bot::{Bot, MessageContext};
use whatsapp_rust::store::SqliteStore;
use whatsapp_rust_tokio_transport::TokioWebSocketTransportFactory;
use whatsapp_rust_ureq_http_client::UreqHttpClient;

/// Get the appropriate data directory for the current platform
fn get_data_dir() -> PathBuf {
    #[cfg(target_os = "windows")]
    {
        // Use %LOCALAPPDATA%\whatsapp-rust on Windows
        std::env::var("LOCALAPPDATA")
            .map(PathBuf::from)
            .unwrap_or_else(|_| PathBuf::from("."))
            .join("whatsapp-rust")
    }

    #[cfg(not(target_os = "windows"))]
    {
        // Use ~/.local/share/whatsapp-rust on Linux/macOS
        std::env::var("HOME")
            .map(PathBuf::from)
            .map(|p| p.join(".local").join("share").join("whatsapp-rust"))
            .unwrap_or_else(|_| PathBuf::from("."))
    }
}

/// Get the database file path
fn get_db_path() -> PathBuf {
    get_data_dir().join("session.db")
}

/// Setup graceful shutdown handler
async fn shutdown_signal() {
    // On all platforms, we use tokio's ctrl_c which works cross-platform
    tokio::signal::ctrl_c()
        .await
        .expect("Failed to install Ctrl+C handler");

    info!("Shutdown signal received (Ctrl+C)");
}

fn main() {
    // Initialize logging with timestamps
    env_logger::Builder::from_env(env_logger::Env::default().default_filter_or("info"))
        .format(|buf, record| {
            use std::io::Write;
            writeln!(
                buf,
                "{} [{:<5}] [{}] - {}",
                Local::now().format("%Y-%m-%d %H:%M:%S"),
                record.level(),
                record.target(),
                record.args()
            )
        })
        .init();

    // Print startup banner
    println!();
    println!("  WhatsApp-Rust Windows Bot");
    println!("  ========================");
    println!();

    // Ensure data directory exists
    let data_dir = get_data_dir();
    if let Err(e) = std::fs::create_dir_all(&data_dir) {
        error!("Failed to create data directory: {}", e);
        return;
    }

    let db_path = get_db_path();
    info!("Data directory: {}", data_dir.display());
    info!("Database path: {}", db_path.display());

    // Build the async runtime
    let rt = tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
        .expect("Failed to build tokio runtime");

    rt.block_on(async {
        // Initialize SQLite backend
        let db_path_str = db_path.to_string_lossy().to_string();
        let backend = match SqliteStore::new(&db_path_str).await {
            Ok(store) => Arc::new(store),
            Err(e) => {
                error!("Failed to create SQLite backend: {}", e);
                return;
            }
        };
        info!("SQLite backend initialized successfully.");

        // Setup transport and HTTP client
        let transport_factory = TokioWebSocketTransportFactory::new();
        let http_client = UreqHttpClient::new();

        // Build the bot
        let mut bot = Bot::builder()
            .with_backend(backend)
            .with_transport_factory(transport_factory)
            .with_http_client(http_client)
            .on_event(move |event, client| async move {
                match event {
                    Event::PairingQrCode { code, timeout } => {
                        println!();
                        println!("========================================");
                        println!("Scan this QR code with WhatsApp");
                        println!("(Valid for {} seconds)", timeout.as_secs());
                        println!("========================================");
                        println!();
                        println!("{}", code);
                        println!();
                        println!("========================================");
                    }

                    Event::PairingCode { code, timeout } => {
                        println!();
                        println!("========================================");
                        println!("PAIR CODE (valid for {} seconds):", timeout.as_secs());
                        println!();
                        println!("Enter this code on your phone:");
                        println!("WhatsApp > Linked Devices > Link a Device");
                        println!("> Link with phone number instead");
                        println!();
                        println!("    >>> {} <<<", code);
                        println!();
                        println!("========================================");
                    }

                    Event::Message(msg, info) => {
                        let ctx = MessageContext {
                            message: msg,
                            info,
                            client,
                        };

                        // Simple ping-pong handler
                        if let Some(text) = ctx.message.text_content() {
                            let text_lower = text.to_lowercase();
                            if text_lower == "ping" {
                                info!("Received ping from {}", ctx.info.source.sender);

                                let reply = wa::Message {
                                    conversation: Some("pong".to_string()),
                                    ..Default::default()
                                };

                                if let Err(e) = ctx.send_message(reply).await {
                                    error!("Failed to send pong: {}", e);
                                } else {
                                    info!("Sent pong reply");
                                }
                            }
                        }
                    }

                    Event::Connected(_) => {
                        println!();
                        info!("Bot connected successfully!");
                        println!("  Send 'ping' to get 'pong' response");
                        println!("  Press Ctrl+C to exit");
                        println!();
                    }

                    Event::LoggedOut(_) => {
                        error!("Bot was logged out!");
                    }

                    _ => {}
                }
            })
            .build()
            .await
            .expect("Failed to build bot");

        // Start the bot
        let bot_handle = match bot.run().await {
            Ok(handle) => handle,
            Err(e) => {
                error!("Bot failed to start: {}", e);
                return;
            }
        };

        // Wait for either the bot to finish or shutdown signal
        tokio::select! {
            result = bot_handle => {
                match result {
                    Ok(()) => info!("Bot finished normally"),
                    Err(e) => error!("Bot task panicked: {}", e),
                }
            }
            _ = shutdown_signal() => {
                info!("Shutting down...");
            }
        }

        info!("Bot stopped");
    });

    println!();
    println!("Goodbye!");
}
