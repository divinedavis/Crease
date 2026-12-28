import { scanRedirect } from '@/lib/scan';

/**
 * /app — the code on the home page. An iPhone goes to the App Store once the
 * app is there; everything else, and every iPhone until then, gets the form.
 */
export default async function AppScan() {
  return scanRedirect('qr-site', '/order');
}
