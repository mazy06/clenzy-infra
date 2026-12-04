import { chromium } from 'playwright';

const portfolio = new URL(process.env.PORTFOLIO_ORIGIN);
const entry = new URL(process.env.DEMO_ENTRY_URL ?? 'https://demo.baitly.fr/demo/launch');
const probe = process.argv.includes('--probe');
const local = entry.origin === 'http://localhost:4390' && portfolio.origin === 'http://127.0.0.1:4201';
if ((!local && (portfolio.protocol !== 'https:' || entry.origin !== 'https://demo.baitly.fr'))
    || portfolio.href !== portfolio.origin + '/'
    || entry.href !== entry.origin + '/demo/launch') {
  throw new Error('Renseigner une origine de portfolio et le point d’entrée exact de la démo Baitly.');
}

const browser = await chromium.launch({
  executablePath: process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE || undefined,
});
try {
  const page = await browser.newPage({ locale: 'fr-FR' });
  const staging = [];
  await page.route(/https?:\/\/(?:app|auth)\.clenzy\.fr(?=\/|$)/, route => {
    staging.push(new URL(route.request().url()).hostname);
    return route.abort();
  });

  // Avant l’activation du portfolio, seul le document parent est simulé.
  // La session, les fenêtres intégrées et les API utilisent toujours le vrai PMS.
  if (probe) {
    await page.route(portfolio.origin + '/.well-known/baitly-iframe', route => route.fulfill({
      contentType: 'text/html',
      body: '<!doctype html><iframe sandbox="allow-scripts allow-same-origin allow-forms allow-downloads" ' +
        'allow="fullscreen" referrerpolicy="origin" style="width: 100%; height: 85vh"></iframe>',
    }));
    await page.goto(portfolio.origin + '/.well-known/baitly-iframe');
    const status = await page.evaluate(async url => {
      const response = await fetch(url, { cache: 'no-store' });
      return response.ok && (await response.json()).ready === true;
    }, new URL('/demo/status', entry).href);
    if (!status) throw new Error('Le statut de la démo ne répond pas depuis l’origine du portfolio.');
    await page.locator('iframe').evaluate((frame, url) => { frame.src = url; }, entry.href);
  } else {
    await page.goto(portfolio.origin + '/projets/baitly');
    await page.locator('#demo-pms').scrollIntoViewIfNeeded();
  }

  const iframe = page.locator(probe ? 'iframe' : '#demo-pms iframe');
  const frame = await (await iframe.elementHandle({ timeout: 15_000 })).contentFrame();
  await frame.waitForURL(url => url.origin === entry.origin && url.pathname === '/planning', {
    timeout: 35_000,
  });
  await frame.locator('[data-planning-bar]').first().waitFor({ timeout: 25_000 });

  const profile = await frame.evaluate(async () => {
    const response = await fetch('/api/me', { cache: 'no-store' });
    if (!response.ok) return null;
    return response.json();
  });
  if (profile?.email !== 'visiteur@example.invalid' || profile?.organizationName !== 'Baitly Démonstration'
      || profile?.role !== 'HOST') {
    throw new Error('La session du PMS n’est pas rattachée au compte fictif attendu.');
  }

  if (!probe) {
    const section = page.locator('#demo-pms');
    await section.getByRole('button', { name: 'Plein écran', exact: true }).click();
    await section.getByRole('button', { name: 'Quitter le plein écran', exact: true }).waitFor();
    await section.getByRole('button', { name: 'Quitter le plein écran', exact: true }).click();
  }
  for (const [path, sample] of [
    ['/directory?tab=guests', 'Camille Démo'],
    ['/billing?tab=invoices', 'DEMO-FACTURE-001'],
    ['/documents?tab=message-templates', 'Préparer une arrivée'],
  ]) {
    await frame.goto(entry.origin + path, { waitUntil: 'domcontentloaded' });
    await frame.getByText(sample, { exact: true }).first().waitFor({ timeout: 20_000 });
  }
  if (staging.length) throw new Error('Le navigateur a tenté de joindre le staging.');
  console.log('Session automatique, planning et modules avec données fictives vérifiés dans le cadre.');
} finally {
  await browser.close();
}
