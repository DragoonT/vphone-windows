import React, {useState} from 'react';
import Layout from '@theme/Layout';
import Link from '@docusaurus/Link';
import useBaseUrl from '@docusaurus/useBaseUrl';
import {messages as m, olderVideo, video} from '../data/home';
import styles from './index.module.css';

function Shot({name, label}) {
  return <figure className={styles.shot}>
    <img src={useBaseUrl(`/img/window-${name}.png`)} alt={`${label} — ${m.screenshot}`} loading="lazy" />
    <figcaption>{label}</figcaption>
  </figure>;
}

function Choice({label, options, value, onChange}) {
  return <div className={styles.choice} role="group" aria-label={label}>
    {options.map(([id, text]) => <button key={id} type="button" aria-pressed={value === id} onClick={() => onChange(id)}>{text}</button>)}
  </div>;
}

// Folded and unfolded pictures of the same screen lie on top of each other, so the page does not
// move when one is chosen.
function DuoShots() {
  const [screen, setScreen] = useState('home');
  const [position, setPosition] = useState('unfolded');
  const base = useBaseUrl('/img/window-duo');
  return <div className={styles.duo}>
    <div className={styles.choices}>
      <Choice label={m.duoPosition} value={position} onChange={setPosition} options={[['folded', m.folded], ['unfolded', m.unfolded]]} />
      <Choice label={m.duoScreen} value={screen} onChange={setScreen} options={[['home', m.home], ['settings', m.settings]]} />
    </div>
    <div className={styles.stage}>
      {['home', 'settings'].flatMap(s => ['folded', 'unfolded'].map(p => {
        const shown = s === screen && p === position;
        return <img key={s + p} className={shown ? styles.shown : undefined} aria-hidden={!shown} loading="lazy"
          src={`${base}${s === 'settings' ? '-settings' : ''}${p === 'folded' ? '-folded' : ''}.png`}
          width={p === 'folded' ? 582 : 847} height={p === 'folded' ? 899 : 634}
          alt={`${m[s]}, ${m[p].toLowerCase()} — ${m.duoScreenshot}`} />;
      }))}
    </div>
    <p className={styles.duoNote}>{m.duoNote} <Link to="/docs/guide/phone-folder#which-phone">{m.duoLink} →</Link></p>
  </div>;
}

function Section({title, sub, children, tint = false}) {
  return <section className={tint ? styles.bandTint : styles.band}>
    <div className="container">
      <div className={styles.heading}>
        <h2>{title}</h2>
        {sub && <p>{sub}</p>}
      </div>
      {children}
    </div>
  </section>;
}

export default function Home() {
  const [phone, setPhone] = useState('duo');
  return <Layout title="vphone-windows" description={m.description}>
    <header className={styles.hero}>
      <div className={`container ${styles.heroInner}`}>
        <div className={styles.heroText}>
          <p className={styles.eyebrow}>{m.eyebrow}</p>
          <h1>{m.headline}</h1>
          <p className={styles.lead}>{m.intro}</p>
          <div className={styles.buttons}>
            <Link className="button button--primary button--lg" href="https://github.com/atomsprout/vphone-windows/releases/latest">{m.download}</Link>
            <Link className="button button--secondary button--lg" to="/docs/guide/install">{m.start}</Link>
          </div>
          <p className={styles.fine}>{m.requirements}</p>
        </div>
        <figure className={styles.video}>
          <div className={styles.videoFrame}>
            <iframe
              src={`https://www.youtube-nocookie.com/embed/${video.id}?rel=0&playsinline=1`}
              title={video.title}
              loading="lazy"
              allow="accelerometer; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share"
              referrerPolicy="strict-origin-when-cross-origin"
              allowFullScreen />
          </div>
          <figcaption><Link href={`https://www.youtube.com/shorts/${video.id}`}>{m.watch}</Link> · <Link href={`https://www.youtube.com/shorts/${olderVideo}`}>{m.watchOlder}</Link></figcaption>
        </figure>
      </div>
    </header>

    <main>
      <Section title={m.shotsTitle} sub={phone === 'duo' ? m.duoScreenshot : m.screenshot}>
        <div className={styles.phones}>
          <Choice label={m.phone} value={phone} onChange={setPhone} options={[['iphone16', 'iPhone 16'], ['duo', 'iPhone Duo']]} />
        </div>
        <div hidden={phone !== 'duo'}><DuoShots /></div>
        <div hidden={phone !== 'iphone16'}>
          <div className={styles.shots}>
            {['home', 'settings', 'safari', 'weather'].map(name => <Shot key={name} name={name} label={m[name]} />)}
          </div>
        </div>
      </Section>

      <Section title={m.measured} sub={m.measuredSub} tint>
        <dl className={styles.figures}>
          {['launch', 'scroll', 'game', 'idle'].map(key => <div key={key} className={styles.figure}>
            <dd>{m[`${key}Value`]}</dd>
            <dt>{m[key]}</dt>
          </div>)}
        </dl>
        <p className={styles.method}>{m.method} <Link to="/docs/benchmarks">{m.benchmarks}</Link></p>
      </Section>

      <Section title={m.stateTitle} sub={m.stateSub}>
        <div className={styles.columns}>
          <div className={`${styles.card} ${styles.good}`}>
            <h3>{m.worksTitle}</h3>
            <ul>{[1, 2, 3, 4].map(n => <li key={n}>{m[`works${n}`]}</li>)}</ul>
            <Link to="/docs/compatibility">{m.compatibility} →</Link>
          </div>
          <div className={`${styles.card} ${styles.warn}`}>
            <h3>{m.limitsTitle}</h3>
            <ul>{[1, 2, 3, 4].map(n => <li key={n}>{m[`limits${n}`]}</li>)}</ul>
            <Link to="/docs/ROADMAP">{m.roadmap} →</Link>
          </div>
        </div>
      </Section>

      <Section title={m.stepsTitle} sub={m.stepsSub} tint>
        <ol className={styles.steps}>
          {[1, 2, 3, 4].map(n => <li key={n}><span>{n}</span><p>{m[`step${n}`]}</p></li>)}
        </ol>
        <div className={styles.buttonsCenter}>
          <Link className="button button--primary" to="/docs/guide/install">{m.install}</Link>
          <Link className="button button--secondary" to="/docs/guide/phone-folder">{m.phoneFolder}</Link>
          <Link className="button button--secondary" to="/docs/build">{m.build}</Link>
        </div>
      </Section>

      <Section title={m.thanksTitle}>
        <div className={styles.thanks}>
          <p>{m.thanksUpstream} <Link to="/docs/forks">Forks and upstreams →</Link></p>
          <p>Thanks to weishu (<Link href="https://x.com/weishu1024">@weishu1024</Link>) for the many discussions we had early on, and for the insights and ideas that came from our discussions.</p>
        </div>
      </Section>

      <div className="container"><p className={styles.notice}>{m.notice}</p></div>
    </main>
  </Layout>;
}
