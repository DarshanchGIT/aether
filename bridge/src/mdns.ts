import os from 'node:os';
import { Bonjour } from 'bonjour-service';
import type { BridgeConfig } from './types.js';

export interface MdnsBroadcaster {
  stop: () => Promise<void>;
}

/**
 * Publishes `_aether._tcp` via mDNS so paired or nearby mobile apps discover
 * this host automatically on the local Wi-Fi network.
 */
export function startMdnsBroadcaster(config: BridgeConfig): MdnsBroadcaster {
  if (process.env.AETHER_DISABLE_MDNS === '1') {
    return {
      stop: async () => {},
    };
  }

  try {
    const bonjour = new Bonjour();
    const hostname = os.hostname();
    const service = bonjour.publish({
      name: `aether-${hostname}-${config.machineId.slice(0, 8)}`,
      type: 'aether',
      protocol: 'tcp',
      port: config.port,
      txt: {
        machineId: config.machineId,
        hostname,
        version: '1',
      },
    });

    service.on?.('error', (err: unknown) => {
      const msg = err instanceof Error ? err.message : String(err);
      console.warn(`[aether] mDNS warning: ${msg}`);
    });

    return {
      stop: async () => {
        await new Promise<void>((resolve) => {
          try {
            bonjour.unpublishAll(() => {
              try {
                bonjour.destroy();
              } catch {
                // ignore
              }
              resolve();
            });
          } catch {
            resolve();
          }
        });
      },
    };
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    console.warn(`[aether] mDNS unavailable: ${msg}`);
    return {
      stop: async () => {},
    };
  }
}
