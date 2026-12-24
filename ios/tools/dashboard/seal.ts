// Seals the address of the owner's own dashboard for one Hasala account (docs/decisions/dashboard-export.md):
//
//   bun ios/tools/dashboard/seal.ts
//
// It asks for the account's id and the address, because neither belongs in this repository or in a shell's history, and
// prints the line for ios/Config/Shared.xcconfig. `DashboardSeal` in the app opens what this makes.

const account = prompt('Account id:')?.trim() ?? '';
const address = prompt('Address of the dashboard:')?.trim() ?? '';

if (!/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(account)) {
  throw new Error('The account id is 36 lowercase characters.');
}
if (!address.startsWith('https://') || new URL(address).origin !== address || address.length > 64) {
  throw new Error(
    'The address is https:// and a host in lower case, with nothing after it, in 64 characters at most.',
  );
}

const bytes = (text: string) => new TextEncoder().encode(text);
const id = await crypto.subtle.importKey('raw', bytes(account), 'HKDF', false, ['deriveKey']);
const key = await crypto.subtle.deriveKey(
  {
    name: 'HKDF',
    hash: 'SHA-256',
    salt: bytes('hasala.dashboard.seal.v1'),
    info: new Uint8Array(),
  },
  id,
  { name: 'AES-GCM', length: 256 },
  false,
  ['encrypt'],
);
const iv = crypto.getRandomValues(new Uint8Array(12));
// Padded, so that the length does not tell how long the host's name is.
const sealed = await crypto.subtle.encrypt({ name: 'AES-GCM', iv }, key, bytes(address.padEnd(64)));

console.log(`\nHASALA_DASHBOARD_SEAL = ${iv.toHex()}${new Uint8Array(sealed).toHex()}`);
