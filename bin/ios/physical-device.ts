import { $ } from "bun";

type RawDevice = {
  identifier: string;
  connectionProperties?: { transportType?: string };
  deviceProperties?: { name?: string; osVersionNumber?: string };
  hardwareProperties?: { reality?: string; platform?: string; udid?: string };
};

type ConnectedDevice = {
  udid: string;
  name: string;
  osVersion: string;
};

const normalize = (value: string): string =>
  value.toLowerCase().replace(/’/g, "'");

const majorVersionOf = (device: ConnectedDevice): number =>
  Number(device.osVersion.split(".")[0]) || 0;

/**
 * Resolve a connected physical iOS device to its UDID.
 * Without a specifier, picks the connected device running the newest iOS.
 */
export const getPhysicalDevice = async (
  specifier?: string,
): Promise<string> => {
  const tmpFile = "/tmp/mochify-devicectl-output.json";
  const result =
    await $`xcrun devicectl list devices --json-output ${tmpFile} 2>/dev/null`
      .quiet()
      .nothrow();

  if (result.exitCode !== 0) {
    console.error("❌ Failed to list devices. Is an iPhone connected?");
    process.exit(1);
  }

  let connected: ConnectedDevice[] = [];
  try {
    const json = JSON.parse(await Bun.file(tmpFile).text());
    const devices: RawDevice[] = json.result?.devices ?? [];
    connected = devices
      .filter(
        (d) =>
          d.hardwareProperties?.reality === "physical" &&
          d.hardwareProperties?.platform === "iOS" &&
          d.connectionProperties?.transportType != null,
      )
      .map((d) => ({
        udid: d.hardwareProperties?.udid ?? d.identifier,
        name: d.deviceProperties?.name ?? "Unknown device",
        osVersion: d.deviceProperties?.osVersionNumber ?? "?",
      }))
      .sort((a, b) => majorVersionOf(b) - majorVersionOf(a));
  } catch {
    console.error("❌ Failed to parse device list output.");
    process.exit(1);
  }

  const [newest] = connected;
  if (!newest) {
    console.error(
      "❌ No physical iOS device connected. Plug in or wake your iPhone and try again.",
    );
    process.exit(1);
  }

  const pick = (device: ConnectedDevice): string => {
    console.log(
      `📱 Using device: ${device.name} (iOS ${device.osVersion}, ${device.udid})`,
    );
    return device.udid;
  };

  if (!specifier) {
    return pick(newest);
  }

  const wanted = normalize(specifier);
  const majorVersion = wanted.match(/^(?:ios\s*)?(\d+)$/)?.[1];

  const tiers = [
    connected.filter((d) => normalize(d.udid) === wanted),
    connected.filter((d) => normalize(d.name) === wanted),
    majorVersion
      ? connected.filter((d) => String(majorVersionOf(d)) === majorVersion)
      : [],
    connected.filter((d) => normalize(d.name).includes(wanted)),
  ];
  const matches = tiers.find((tier) => tier.length > 0) ?? [];

  const [match] = matches;
  if (match && matches.length === 1) {
    return pick(match);
  }

  console.error(
    matches.length === 0
      ? `❌ No connected device matches "${specifier}". Connected devices:`
      : `❌ "${specifier}" matches multiple devices. Connected devices:`,
  );
  for (const d of connected) {
    console.error(`  - ${d.name} (iOS ${d.osVersion}, ${d.udid})`);
  }
  process.exit(1);
};

const isDeviceLocked = (stderr: string): boolean =>
  stderr.includes("Locked") ||
  stderr.includes("locked") ||
  stderr.includes("passcode");

const UNLOCK_ALERT =
  'display alert "Unlock your iPhone" message "Your device must be unlocked to continue." as critical';

const makeLockedNotice = () => {
  let alerted = false;
  return {
    notify: async () => {
      console.log("🔒 Device is locked. Waiting for unlock...");
      if (alerted) return;
      alerted = true;
      const open = await $`pgrep -f ${UNLOCK_ALERT}`.quiet().nothrow();
      if (open.exitCode === 0) return;
      void $`osascript -e ${UNLOCK_ALERT}`
        .quiet()
        .nothrow()
        .then(() => {});
    },
    close: async () => {
      if (alerted) {
        await $`pkill -f ${UNLOCK_ALERT}`.quiet().nothrow();
      }
    },
  };
};

/**
 * Run `xcrun devicectl device <args>`, retrying while the iPhone is locked.
 */
export const runDevicectl = async (opts: {
  args: string[];
  failureMessage: string;
}): Promise<void> => {
  const notice = makeLockedNotice();
  while (true) {
    const result = await $`xcrun devicectl device ${opts.args}`
      .quiet()
      .nothrow();
    if (result.exitCode === 0) {
      await notice.close();
      return;
    }

    const stderr = result.stderr.toString();
    if (isDeviceLocked(stderr)) {
      await notice.notify();
      await Bun.sleep(2000);
      continue;
    }
    console.error(`❌ ${opts.failureMessage}`);
    console.error(stderr);
    process.exit(1);
  }
};
