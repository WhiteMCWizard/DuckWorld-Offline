use std::{
    env,
    error::Error,
    fs::{self, File},
    io,
    path::{Path, PathBuf},
    process::{Command, ExitCode},
    thread,
    time::Duration,
};

use sha2::{Digest, Sha256};

#[cfg(windows)]
use std::os::windows::ffi::OsStrExt;

#[cfg(windows)]
use windows::{
    core::PCWSTR,
    Win32::Foundation::HANDLE,
    Win32::Security::{GetTokenInformation, TokenElevation, TOKEN_ELEVATION, TOKEN_QUERY},
    Win32::System::Threading::{GetCurrentProcess, OpenProcessToken},
    Win32::UI::Shell::ShellExecuteW,
    Win32::UI::WindowsAndMessaging::SW_SHOWNORMAL,
};

const INSTALLER_URL: &str =
    "https://archive.org/download/duck-world-installer_202312/DuckWorld-installer.exe";

const INSTALLER_SHA256: &str = "a799270de65987271edf473f5fbfb2670011d21ce1bccafbe2ddd17775196497";

const DLL_NAME: &str = "Assembly-CSharp.dll";

const DLL_URL: &str =
    "https://github.com/WhiteMCWizard/DuckWorld-Offline/releases/latest/download/Assembly-CSharp.dll";

const DOWNLOAD_TIMEOUT: Duration = Duration::from_secs(30 * 60);
const DOWNLOAD_ATTEMPTS: usize = 3;

fn main() -> ExitCode {
    #[cfg(windows)]
    {
        if !is_elevated() {
            println!("Requesting administrator privileges...");
            return match relaunch_elevated() {
                Ok(()) => ExitCode::SUCCESS,
                Err(error) => finish(Err(error)),
            };
        }
    }

    finish(run_installer())
}

/// Shows how it went and waits for Enter, so the window never storms off without explaining itself.
fn finish(result: Result<(), Box<dyn Error>>) -> ExitCode {
    let code = match result {
        Ok(()) => {
            println!("Done!");
            ExitCode::SUCCESS
        }
        Err(error) => {
            eprintln!("Installation failed: {error}");
            ExitCode::FAILURE
        }
    };

    println!("Press Enter to exit...");
    let mut buf = String::new();
    let _ = io::stdin().read_line(&mut buf);

    code
}

fn run_installer() -> Result<(), Box<dyn Error>> {
    if env::consts::OS != "windows" {
        return Err("Unsupported OS: this installer is only for Windows.".into());
    }

    let temp = env::temp_dir().join("duckworld-offline-installer");
    fs::create_dir_all(&temp)?;

    let result = install(&temp);
    let _ = fs::remove_dir_all(&temp);
    result
}

fn install(temp: &Path) -> Result<(), Box<dyn Error>> {
    let game_dir = install_windows(temp)?;

    println!("Downloading patched DLL...");
    let dll_path = temp.join(DLL_NAME);
    download(DLL_URL, &dll_path)?;

    println!("Copying DLL...");
    patch_dll(&game_dir.join("DuckWorld_Data").join("Managed"), &dll_path)?;

    // The game runs fine without mods, so this one is allowed to fail.
    println!("Unlocking game folder for mods...");
    if let Err(error) = unlock_game_dir(&game_dir) {
        eprintln!("Warning: mods may need administrator rights: {error}");
    }

    Ok(())
}

/// Swaps in the patched DLL, tucking the original safely away first.
fn patch_dll(managed: &Path, patched: &Path) -> Result<(), Box<dyn Error>> {
    let current = managed.join(DLL_NAME);
    if !current.is_file() {
        return Err(format!("DuckWorld was not found at {}", managed.display()).into());
    }

    // Never overwrite an existing backup: by now the current DLL could be a patched one.
    let backup = managed.join(format!("{DLL_NAME}.original"));
    if !backup.exists() {
        fs::copy(&current, &backup)?;
    }

    fs::copy(patched, &current)?;
    Ok(())
}

/// Lets normal users write to the whole game folder, so BepInEx and its plugins never need admin rights.
/// That includes the exe and uninstall.exe: handy for mods, but any local user can change them too.
fn unlock_game_dir(game_dir: &Path) -> Result<(), Box<dyn Error>> {
    // Full path, because we're elevated and shouldn't run whatever icacls.exe sits in Downloads.
    let system_root = env::var_os("SystemRoot").ok_or("SystemRoot is not set")?;
    let icacls = Path::new(&system_root).join("System32").join("icacls.exe");

    // S-1-5-32-545 is the Users group, whatever language Windows speaks.
    run(Command::new(icacls)
        .arg(game_dir)
        .args(["/grant", "*S-1-5-32-545:(OI)(CI)M"]))
}

#[cfg(windows)]
fn is_elevated() -> bool {
    unsafe {
        let mut token = HANDLE::default();
        if OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut token).is_err() {
            return false;
        }

        let mut elevation = TOKEN_ELEVATION::default();
        let mut size = 0u32;
        let ok = GetTokenInformation(
            token,
            TokenElevation,
            Some(&mut elevation as *mut _ as *mut _),
            std::mem::size_of::<TOKEN_ELEVATION>() as u32,
            &mut size,
        );

        ok.is_ok() && elevation.TokenIsElevated != 0
    }
}

#[cfg(windows)]
fn relaunch_elevated() -> Result<(), Box<dyn Error>> {
    let exe = env::current_exe()?;
    let exe_wide: Vec<u16> = exe
        .as_os_str()
        .encode_wide()
        .chain(std::iter::once(0))
        .collect();
    let verb: Vec<u16> = "runas\0".encode_utf16().collect();

    unsafe {
        let result = ShellExecuteW(
            None,
            PCWSTR(verb.as_ptr()),
            PCWSTR(exe_wide.as_ptr()),
            PCWSTR::null(),
            PCWSTR::null(),
            SW_SHOWNORMAL,
        );

        // ShellExecuteW returns a value > 32 on success.
        if (result.0 as isize) <= 32 {
            return Err(
                "could not get administrator rights (was the Windows prompt declined?)".into(),
            );
        }
    }

    Ok(())
}

fn install_windows(temp: &Path) -> Result<PathBuf, Box<dyn Error>> {
    let installer = temp.join("DuckWorld-installer.exe");

    println!("Downloading Windows installer...");
    download(INSTALLER_URL, &installer)?;
    verify_sha256(&installer, INSTALLER_SHA256)?;

    println!("Running silent install...");
    run(Command::new(&installer).arg("/S"))?;

    Ok(PathBuf::from(r"C:\Program Files (x86)\DuckWorld"))
}

/// This file is about to run as admin, so it had better be who it says it is.
fn verify_sha256(path: &Path, expected: &str) -> Result<(), Box<dyn Error>> {
    let mut hasher = Sha256::new();
    io::copy(&mut File::open(path)?, &mut hasher)?;
    let actual = format!("{:x}", hasher.finalize());

    if actual != expected {
        return Err(format!(
            "Checksum mismatch for {}: expected {expected}, got {actual}",
            path.display()
        )
        .into());
    }

    Ok(())
}

fn download(url: &str, path: &Path) -> Result<(), Box<dyn Error>> {
    let client = reqwest::blocking::Client::builder()
        .timeout(DOWNLOAD_TIMEOUT)
        .connect_timeout(Duration::from_secs(30))
        .user_agent(concat!(
            "duckworld-offline-installer/",
            env!("CARGO_PKG_VERSION")
        ))
        .build()?;

    let mut last_error = None;

    for attempt in 1..=DOWNLOAD_ATTEMPTS {
        match download_once(&client, url, path) {
            Ok(()) => return Ok(()),
            Err(error) => {
                last_error = Some(error.to_string());
                let _ = fs::remove_file(path);

                if attempt < DOWNLOAD_ATTEMPTS {
                    println!("Download failed, retrying ({attempt}/{DOWNLOAD_ATTEMPTS})...");
                    thread::sleep(Duration::from_secs(2 * attempt as u64));
                }
            }
        }
    }

    Err(format!(
        "Download failed after {DOWNLOAD_ATTEMPTS} attempts: {}",
        last_error.unwrap_or_else(|| "unknown error".to_string())
    )
    .into())
}

fn download_once(
    client: &reqwest::blocking::Client,
    url: &str,
    path: &Path,
) -> Result<(), Box<dyn Error>> {
    let mut response = client.get(url).send()?.error_for_status()?;
    let mut file = File::create(path)?;
    io::copy(&mut response, &mut file)?;
    Ok(())
}

fn run(cmd: &mut Command) -> Result<(), Box<dyn Error>> {
    let status = cmd.status()?;

    if !status.success() {
        return Err(format!("Command failed with status: {status}").into());
    }

    Ok(())
}
