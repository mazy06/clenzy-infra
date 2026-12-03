import { fileURLToPath } from 'node:url';
import { chromium } from 'playwright';

function httpsUrl(value, label) {
  const url = new URL(value);
  if (url.protocol !== 'https:' || url.username || url.password || url.search || url.hash) {
    throw new Error(`${label} doit être une URL HTTPS sans identifiants, paramètres ni fragment.`);
  }
  return url;
}

export async function verifyDemo({ portfolio, entry, launch = () => chromium.launch() }) {
  const portfolioUrl = httpsUrl(portfolio, 'Le portfolio');
  const demo = httpsUrl(entry, 'La démo');
  const origin = portfolioUrl.origin;
  if (portfolioUrl.href !== origin + '/') {
    throw new Error('Renseigner uniquement l’origine publique du portfolio.');
  }
  if (demo.origin !== 'https://demo.baitly.fr' || demo.pathname !== '/demo/launch' || demo.origin === origin) {
    throw new Error('Utiliser le point d’entrée réservé à demo.baitly.fr et l’origine du portfolio.');
  }

  const browser = await launch();
  try {
    const page = await browser.newPage();
    const probe = origin + '/.well-known/baitly-demo-preflight';
    // Le parent local à la recette reproduit l’origine et les permissions du portfolio.
    // Les requêtes de l’iframe, y compris celles de session, atteignent la vraie démo.
    await page.route(probe, route => route.fulfill({
      contentType: 'text/html',
      body: '<!doctype html><iframe id="pms" title="PMS Baitly" ' +
        'sandbox="allow-scripts allow-same-origin allow-forms" allow="fullscreen" ' +
        'referrerpolicy="origin" style="width: 100%; height: 85vh"></iframe>',
    }));
    await page.goto(probe);
    const iframe = page.locator('#pms');
    const handle = await iframe.elementHandle();
    const frame = await handle?.contentFrame();
    if (!frame) throw new Error('Le cadre de test est indisponible.');

    await iframe.evaluate((element, url) => { element.src = url; }, demo.href);
    const planning = frame.waitForURL(url => url.origin === demo.origin && url.pathname === '/planning', {
      timeout: 30_000,
    });
    try {
      await planning;
      await frame.locator('[data-planning-bar]').first().waitFor({ timeout: 15_000 });
    } catch {
      throw new Error('Le vrai planning avec données de démo doit s’ouvrir dans le cadre, sans écran de connexion.');
    }

    const authentication = await frame.evaluate(async () => {
      const session = await fetch('/api/auth/session', { credentials: 'same-origin', cache: 'no-store' });
      if (!session.ok) return 'unauthenticated';
      const data = await session.json();
      if (data.authenticated !== true || data.roles?.join(',') !== 'HOST') return false;
      const profile = await fetch('/api/me', { cache: 'no-store' });
      if (!profile.ok) return false;
      const user = await profile.json();
      return user.subject === data.subject && user.email === 'portfolio-demo@example.invalid'
        && user.organizationName === 'Baitly Démonstration';
    });
    if (!authentication) {
      throw new Error('Une session automatique rattachée à l’organisation fictive est requise dans le cadre.');
    }
    console.log('Le planning et sa session s’ouvrent depuis une iframe à l’origine du portfolio.');
  } finally {
    await browser.close();
  }
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  verifyDemo({ portfolio: process.env.PORTFOLIO_ORIGIN, entry: process.env.DEMO_ENTRY_URL }).catch(error => {
    console.error(error.message);
    process.exitCode = 1;
  });
}
