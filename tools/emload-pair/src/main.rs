//! Headless pairing helper for EmLoad Desktop.
//!
//! Mirrors `idevice_pair`'s `backend::pairing::remote_file`: generates an
//! RPPairing file over USB using the lockdown channel, which is what current
//! iOS versions require. The Swift app invokes this with `--udid` and
//! `--output` and saves the resulting plist.

use std::{env, path::PathBuf};

use idevice::{
    IdeviceService,
    remote_pairing::{RemotePairingLockdownService, RpPairingFile},
    usbmuxd::{UsbmuxdAddr, UsbmuxdConnection},
};

const HOST_LABEL: &str = "emload-pair";

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut udid: Option<String> = None;
    let mut output: Option<PathBuf> = None;
    let mut args = env::args().skip(1);
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--udid" => udid = args.next(),
            "--output" => output = args.next().map(PathBuf::from),
            other => return Err(format!("unknown argument: {other}").into()),
        }
    }
    let udid = udid.ok_or("--udid is required")?;
    let output = output.ok_or("--output is required")?;

    let mut connection = UsbmuxdConnection::default().await?;
    let devices = connection.get_devices().await?;
    let device = devices
        .iter()
        .find(|device| device.udid == udid)
        .ok_or_else(|| format!("device {udid} is not connected over USB"))?;
    let provider = device.to_provider(UsbmuxdAddr::default(), HOST_LABEL);

    let mut file = RpPairingFile::generate(HOST_LABEL);
    // The first pass pairs through lockdown; the second saves the pairing
    // on the device. This matches idevice_pair's remote_file routine.
    for _ in 0..2 {
        RemotePairingLockdownService::connect(&provider)
            .await?
            .into_client(HOST_LABEL)?
            .connect(&mut file, || async { "000000".to_string() })
            .await?;
    }

    std::fs::write(&output, file.to_bytes())?;
    Ok(())
}
