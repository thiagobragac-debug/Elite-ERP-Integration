import React, { useEffect, useLayoutEffect, useRef, useState } from 'react';
import {
  ABRIR_COOKIES_EVENT,
  gravarConsentimento,
  lerConsentimento,
  temRastreador,
  type ConsentValue,
} from '../../lib/consent';
import { eventoDoLink, trackLanding } from '../../lib/landingTrack';
import { TEMA_LANDING_KEY, temaInicial } from '../../lib/temaLanding';
import { textoConfigurado } from '../../lib/textosDoSite';
import { useNoNavegador } from '../../lib/visitante';
import { soDigitos } from '../../utils/contato';
import { CTA_TESTE } from './cta';
import { PERGUNTAS } from './faq';
import { ligarRastreadores, rastreadoresLigados } from './rastreadores';
import { Contato } from './Contato';
import {
  COMPARACAO,
  COM_SINAL,
  EQUIPAMENTOS,
  HISTORIA,
  INSTALAR,
  MODULOS,
  NOTAS_DA_ABERTURA,
  PERFIS,
  SEM_SINAL,
  SUBTITULO,
  TITULO,
  textoDoAdmin,
} from './conteudo';
import { lerDadosDoSite, type DadosDoSite } from './dados';
import { Brinco, Marca, Tela } from './partes';
import { Planos } from './Planos';
import './Inicio.css';

const LINKS: [string, string][] = [
  ['Do nascimento ao abate', '#historia'],
  ['Para a sua fazenda', '#perfis'],
  ['No curral', '#curral'],
  ['O que vem', '#modulos'],
  ['Planos', '#planos'],
  ['Perguntas', '#faq'],
];

const EMAIL_PADRAO = 'contato@tauze.com.br';
// no build não existe janela, e o React avisa se usar o efeito de layout ali
const useEfeitoAntesDaPintura = typeof window === 'undefined' ? useEffect : useLayoutEffect;

const Dados = ({ json }: { json: object }) => (
  <script
    type="application/ld+json"
    dangerouslySetInnerHTML={{ __html: JSON.stringify(json).replace(/</g, '\\u003c') }}
  />
);

export const Inicio: React.FC<{ inicial?: DadosDoSite | null }> = ({ inicial = null }) => {
  const raiz = useRef<HTMLDivElement>(null);
  const menu = useRef<HTMLDetailsElement>(null);
  const [dados, setDados] = useState<DadosDoSite | null>(inicial);
  const [escolha, setEscolha] = useState<ConsentValue>(null);
  const [preferencias, setPreferencias] = useState(false);

  // O tema fica no elemento, fora do React: a página gravada no build já nasce certa e não pisca.
  useEfeitoAntesDaPintura(() => {
    raiz.current?.setAttribute('data-tema', temaInicial());
  }, []);
  const trocarTema = () => {
    const novo = raiz.current?.getAttribute('data-tema') === 'dark' ? 'light' : 'dark';
    raiz.current?.setAttribute('data-tema', novo);
    try {
      localStorage.setItem(TEMA_LANDING_KEY, novo);
    } catch {
      // armazenamento bloqueado: vale só para esta visita
    }
  };

  useEffect(() => {
    let vivo = true;
    void lerDadosDoSite().then((novo) => {
      if (vivo) {
        // falha de rede não apaga o que a página já mostrava
        setDados((atual) => ({
          site: { ...atual?.site, ...novo.site },
          planos: novo.planos ?? atual?.planos ?? null,
          campanha: novo.planos ? novo.campanha : (atual?.campanha ?? null),
        }));
      }
    });
    return () => {
      vivo = false;
    };
  }, []);

  const site = dados?.site ?? {};
  const whatsapp = soDigitos(site.landing_whatsapp);
  const email = site.landing_contact_email || EMAIL_PADRAO;
  const mostrarFaq = site.landing_show_faq !== false;
  const perguntas = site.landing_faq_items?.length ? site.landing_faq_items : PERGUNTAS;
  const depoimentos = site.landing_testimonials ?? [];
  const links = LINKS.filter(([, href]) => mostrarFaq || href !== '#faq');

  const descricao = textoConfigurado(site.landing_seo_description);
  useEffect(() => {
    if (descricao) {
      document.querySelector('meta[name="description"]')?.setAttribute('content', descricao);
    }
  }, [descricao]);

  // Medição e chat só depois do aceite explícito (LGPD).
  const rastreio = temRastreador(site);
  const noNavegador = useNoNavegador(() => true, false);
  const guardado = useNoNavegador<ConsentValue>(lerConsentimento, null);
  const consentimento = escolha ?? guardado;
  const avisoAberto = preferencias || (noNavegador && rastreio && consentimento === null);
  const { landing_analytics_id, landing_pixel_id, landing_chat_script } = site;
  useEffect(() => {
    const abrir = () => setPreferencias(true);
    window.addEventListener(ABRIR_COOKIES_EVENT, abrir);
    return () => window.removeEventListener(ABRIR_COOKIES_EVENT, abrir);
  }, []);
  useEffect(() => {
    if (consentimento === 'all') {
      ligarRastreadores({ landing_analytics_id, landing_pixel_id, landing_chat_script });
    }
  }, [consentimento, landing_analytics_id, landing_pixel_id, landing_chat_script]);
  const escolherCookies = (v: 'all' | 'essential') => {
    gravarConsentimento(v);
    setEscolha(v);
    setPreferencias(false);
    // quem revoga precisa descarregar os scripts já injetados
    if (v !== 'all' && rastreadoresLigados()) {
      window.location.reload();
    }
  };

  const linkWhatsapp = `https://wa.me/${whatsapp}?text=${encodeURIComponent('Olá! Quero conhecer o Tauze.')}`;

  return (
    <div
      ref={raiz}
      className="ini"
      data-tema="dark"
      suppressHydrationWarning
      onClick={(e) => {
        const href = (e.target as HTMLElement).closest('a')?.getAttribute('href');
        const ev = href ? eventoDoLink(href) : null;
        if (ev) {
          trackLanding(ev.nome, ev.params);
        }
        if (href?.startsWith('#') && menu.current) {
          menu.current.open = false;
        }
      }}
    >
      <a href="#conteudo" className="ini-pular">
        Pular para o conteúdo
      </a>

      <header className="ini-topo">
        <div className="ini-largura">
          <a href="#inicio" className="ini-marca">
            <Marca />
            <span>Tauze</span>
          </a>
          <nav className="ini-links" aria-label="Seções da página">
            {links.map(([rotulo, href]) => (
              <a key={href} href={href}>
                {rotulo}
              </a>
            ))}
          </nav>
          <div className="ini-acoes">
            <button
              type="button"
              className="ini-tema"
              onClick={trocarTema}
              aria-label="Trocar entre tema claro e escuro"
              title="Trocar entre tema claro e escuro"
            >
              <svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true">
                <circle cx="12" cy="12" r="8" fill="none" stroke="currentColor" strokeWidth="1.8" />
                <path d="M12 4a8 8 0 0 1 0 16Z" fill="currentColor" />
              </svg>
            </button>
            <a href="/login" className="ini-entrar">
              Entrar
            </a>
            <a href="/cadastro" className="ini-botao ini-botao-topo">
              Teste grátis
            </a>
            {/* <details>: o menu do celular abre mesmo antes de o código da página chegar */}
            <details className="ini-menu" ref={menu}>
              <summary aria-label="Menu">
                <svg viewBox="0 0 24 24" width="22" height="22" aria-hidden="true">
                  <path d="M4 7h16M4 12h16M4 17h16" stroke="currentColor" strokeWidth="2" />
                </svg>
              </summary>
              <nav aria-label="Menu">
                {links.map(([rotulo, href]) => (
                  <a key={href} href={href}>
                    {rotulo}
                  </a>
                ))}
                <a href="/login">Entrar</a>
              </nav>
            </details>
          </div>
        </div>
      </header>

      <main id="conteudo" tabIndex={-1}>
        <section id="inicio" className="ini-abertura">
          <div className="ini-largura">
            <div className="ini-abertura-texto">
              <h1>{textoDoAdmin(site.landing_hero_title, TITULO)}</h1>
              <div>
                <p>{textoDoAdmin(site.landing_hero_subtitle, SUBTITULO)}</p>
                <div className="ini-abertura-acoes">
                  <a href="/cadastro" className="ini-botao">
                    {CTA_TESTE}
                  </a>
                  <a href="#planos">Ver planos e preços</a>
                </div>
                <small>Todos os módulos liberados no teste. Não pede cartão de crédito.</small>
              </div>
            </div>
            <Tela
              arquivo="lotes"
              largura={1500}
              altura={1309}
              alt="Tela de lotes do Tauze com quatro lotes, 532 animais, ganho médio diário real ao lado da meta e data projetada do peso-alvo."
              celular={{ arquivo: 'lotes-cel', largura: 720, altura: 849 }}
              urgente
              legenda="Tela de Lotes. As fotos desta página são do próprio sistema, com os dados de uma fazenda de exemplo."
            />
            <dl className="ini-notas">
              {NOTAS_DA_ABERTURA.map(([t, d]) => (
                <div key={t}>
                  <dt>{t}</dt>
                  <dd>{d}</dd>
                </div>
              ))}
            </dl>
          </div>
        </section>

        <section id="historia" className="ini-secao ini-fundo">
          <div className="ini-largura ini-historia">
            <div className="ini-historia-texto">
              <div className="ini-historia-titulo">
                <Brinco numero="2147" />
                <div>
                  <h2>A vida do 2147 numa ficha só</h2>
                  <p>
                    Quem é a mãe, quanto pesou em cada passagem pelo curral, o que tomou, por onde
                    passou e quanto custou. Cada linha foi lançada uma vez, por quem estava lá.
                  </p>
                </div>
              </div>
              <ol className="ini-passos">
                {HISTORIA.map((p) => (
                  <li key={p.data}>
                    <span>{p.data}</span>
                    <h3>{p.titulo}</h3>
                    <p>{p.texto}</p>
                  </li>
                ))}
              </ol>
            </div>
            <div className="ini-historia-telas">
              <Tela
                arquivo="animal"
                largura={1500}
                altura={931}
                alt="Ficha do animal 2147: 492 kg, ganho de 1,324 kg por dia, previsão de abate em 08/01/2027 e bloqueio por carência até 30/12/2026, com a curva de peso desde a desmama."
                celular={{ arquivo: 'animal-cel', largura: 720, altura: 849 }}
                legenda="Ficha do animal, com a curva de peso e a carência."
              />
              <Tela
                arquivo="custos"
                largura={990}
                altura={685}
                alt="Custo do animal 2147: nutrição R$ 1.612,40, sanidade R$ 96,40, reprodução R$ 148,60, diversos R$ 928,95, total de R$ 2.786,35 e R$ 181,72 por arroba produzida."
                celular={{ arquivo: 'custos-cel', largura: 720, altura: 1145 }}
                legenda="O custo do mesmo animal, por tipo de gasto e por arroba produzida."
              />
            </div>
          </div>
        </section>

        <section id="perfis" className="ini-secao">
          <div className="ini-largura">
            <div className="ini-cabeca">
              <h2>Cada fazenda acompanha um número</h2>
              <p>
                Escolha o seu sistema de produção. Os números abaixo são da fazenda de exemplo; os
                seus saem do que você lançar.
              </p>
            </div>
            <nav className="ini-perfis-links" aria-label="Sistemas de produção">
              {PERFIS.map((p) => (
                <a key={p.id} href={`#${p.id}`}>
                  {p.nome}
                </a>
              ))}
            </nav>
            {PERFIS.map((p) => (
              <article key={p.id} id={p.id} className={`ini-perfil ini-perfil-${p.id}`}>
                <div className="ini-perfil-texto">
                  <div>
                    <h3>{p.nome}</h3>
                    <p className="ini-numero">
                      <strong>{p.numero}</strong> {p.unidade}
                    </p>
                  </div>
                  <div>
                    <p>{p.texto}</p>
                    <ul>
                      {p.itens.map((i) => (
                        <li key={i}>{i}</li>
                      ))}
                    </ul>
                  </div>
                </div>
                <Tela
                  {...p.tela}
                  celular={p.telaCelular}
                  className={p.telaCelular ? '' : 'ini-larga'}
                />
              </article>
            ))}
          </div>
        </section>

        <section id="curral" className="ini-curral">
          <div className="ini-largura">
            <div className="ini-curral-texto">
              <h2>Acabou o sinal, o manejo continua</h2>
              <p>
                Com sinal, o celular guarda sozinho os animais, lotes, pastos e produtos da fazenda.
                O que for lançado sem sinal fica no aparelho e sobe sozinho quando a internet volta,
                sem duplicar.
              </p>
              <div className="ini-sinal">
                <div>
                  <h3>Funciona sem internet</h3>
                  <ul>
                    {SEM_SINAL.map((i) => (
                      <li key={i}>{i}</li>
                    ))}
                  </ul>
                </div>
                <div>
                  <h3>Precisa de internet</h3>
                  <ul>
                    {COM_SINAL.map((i) => (
                      <li key={i}>{i}</li>
                    ))}
                  </ul>
                </div>
              </div>
            </div>
            <Tela
              className="ini-celular"
              arquivo="campo"
              largura={720}
              altura={1560}
              alt="Tela Campo no celular, sem sinal, com três lançamentos esperando envio. No curral: Pesar, Vacinar ou tratar e Mudar de lote. No pasto: Mudar de pasto, Nasceu e Morreu. Trato e máquina: Trato, Cocho, Abastecer, Uso e defeito."
            />
          </div>
        </section>

        <section className="ini-secao">
          <div className="ini-largura ini-pesagem">
            <div>
              <h2>142 garrotes na balança, uma tela</h2>
              <p>
                Digite o peso, aperte Enter e o sistema já está no próximo brinco. Na mesma passada
                dá para apartar por peso, dar a vacina, castrar e desmamar. O ganho de cada um
                aparece na hora.
              </p>
              <dl className="ini-equipamentos">
                {EQUIPAMENTOS.map(([t, d]) => (
                  <div key={t}>
                    <dt>{t}</dt>
                    <dd>{d}</dd>
                  </div>
                ))}
              </dl>
              <details className="ini-instalar">
                <summary>Como instalar no celular</summary>
                <div>
                  {INSTALAR.map(([aparelho, passos]) => (
                    <div key={aparelho}>
                      <h3>{aparelho}</h3>
                      <ol>
                        {passos.map((p) => (
                          <li key={p}>{p}</li>
                        ))}
                      </ol>
                    </div>
                  ))}
                </div>
              </details>
            </div>
            <Tela
              className="ini-larga"
              arquivo="pesagem"
              largura={1500}
              altura={1271}
              alt="Pesagem em massa: lista de brincos com peso anterior, novo peso, evolução, ganho projetado e colunas para apartar, castrar e desmamar."
              legenda="Pesagem em massa, com quatro dos 142 animais já lançados."
            />
          </div>
        </section>

        <section id="modulos" className="ini-secao ini-fundo">
          <div className="ini-largura">
            <div className="ini-cabeca">
              <h2>O que vem no sistema</h2>
              <p>
                A compra de gado vira rebanho e conta a pagar, o trato vira custo, o embarque vira
                conta a receber. No teste está tudo aberto; o que entra em cada plano está na{' '}
                <a href="#planos">tabela de planos</a>.
              </p>
            </div>
            <div className="ini-modulos">
              {MODULOS.map(([titulo, itens]) => (
                <div key={titulo}>
                  <h3>{titulo}</h3>
                  <ul>
                    {itens.map((i) => (
                      <li key={i}>{i}</li>
                    ))}
                  </ul>
                </div>
              ))}
            </div>
            <table className="ini-comparacao">
              <caption>O que muda para quem hoje usa planilha</caption>
              <thead>
                <tr>
                  <td />
                  <th scope="col">Na planilha</th>
                  <th scope="col">No Tauze</th>
                </tr>
              </thead>
              <tbody>
                {COMPARACAO.map(([tarefa, antes, depois]) => (
                  <tr key={tarefa}>
                    <th scope="row">{tarefa}</th>
                    <td data-rotulo="Na planilha">{antes}</td>
                    <td data-rotulo="No Tauze">{depois}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>

        <Planos planos={dados ? dados.planos : undefined} campanha={dados?.campanha ?? null} />

        {depoimentos.length > 0 && (
          <section className="ini-secao ini-fundo">
            <div className="ini-largura">
              <h2>O que dizem os produtores</h2>
              <div className="ini-depoimentos">
                {depoimentos.map((d) => (
                  <blockquote key={d.name + d.text}>
                    <p>{d.text}</p>
                    <footer>
                      {d.name}
                      {d.role && `, ${d.role}`}
                    </footer>
                  </blockquote>
                ))}
              </div>
            </div>
          </section>
        )}

        {mostrarFaq && (
          <section id="faq" className="ini-secao ini-fundo">
            <div className="ini-largura ini-faq">
              <div>
                <h2>Perguntas de quem vai comprar</h2>
                <p>
                  Não achou a sua? <a href="#lead-contact-form">Escreva para nós</a>.
                </p>
              </div>
              <div>
                {perguntas.map((p) => (
                  <details key={p.q}>
                    <summary>{p.q}</summary>
                    <p>{p.a}</p>
                  </details>
                ))}
              </div>
            </div>
            <Dados
              json={{
                '@context': 'https://schema.org',
                '@type': 'FAQPage',
                mainEntity: perguntas.map((p) => ({
                  '@type': 'Question',
                  name: p.q,
                  acceptedAnswer: { '@type': 'Answer', text: p.a },
                })),
              }}
            />
          </section>
        )}

        <section id="lead-contact-form" className="ini-secao">
          <div className="ini-largura ini-contato">
            <div>
              <h2>Comece pelo seu próximo manejo</h2>
              <p>
                Crie a conta hoje e leve o celular para o curral na próxima pesagem. Se preferir
                conversar antes, conte como é a sua fazenda.
              </p>
              <a href="/cadastro" className="ini-botao">
                {CTA_TESTE}
              </a>
              <ul className="ini-canais">
                {whatsapp && (
                  <li>
                    WhatsApp:{' '}
                    <a href={linkWhatsapp} target="_blank" rel="noopener noreferrer">
                      falar agora
                    </a>
                  </li>
                )}
                <li>
                  E-mail: <a href={`mailto:${email}`}>{email}</a>
                </li>
              </ul>
            </div>
            <Contato whatsapp={whatsapp} email={email} />
          </div>
        </section>
      </main>

      <footer className="ini-rodape">
        <div className="ini-largura">
          <div className="ini-rodape-marca">
            <span className="ini-marca">
              <Marca />
              <span>Tauze</span>
            </span>
            <p>Sistema de gestão para fazenda de gado de corte.</p>
          </div>
          <div>
            <h2>Produto</h2>
            <a href="#modulos">O que vem no sistema</a>
            <a href="#planos">Planos e preços</a>
            <a href="/cadastro">Criar conta</a>
            <a href="/login">Entrar</a>
          </div>
          <div>
            <h2>Atendimento</h2>
            <a href="#lead-contact-form">Formulário de contato</a>
            <a href={`mailto:${email}`}>{email}</a>
            {whatsapp && (
              <a href={linkWhatsapp} target="_blank" rel="noopener noreferrer">
                WhatsApp
              </a>
            )}
            {mostrarFaq && <a href="#faq">Perguntas</a>}
          </div>
          <div>
            <h2>Documentos</h2>
            <a href="/termos">Termos de uso</a>
            <a href="/privacidade">Política de privacidade</a>
            {rastreio && (
              <button
                type="button"
                onClick={() => window.dispatchEvent(new Event(ABRIR_COOKIES_EVENT))}
              >
                Preferências de cookies
              </button>
            )}
            {(
              [
                ['Instagram', site.landing_social_instagram],
                ['LinkedIn', site.landing_social_linkedin],
                ['YouTube', site.landing_social_youtube],
              ] as const
            ).map(
              ([rede, url]) =>
                url && (
                  <a key={rede} href={url} target="_blank" rel="noopener noreferrer">
                    {rede}
                  </a>
                )
            )}
          </div>
          <p className="ini-direitos" suppressHydrationWarning>
            © {new Date().getFullYear()} Tauze
          </p>
        </div>
      </footer>

      {dados?.planos && dados.planos.length > 0 && (
        <Dados
          json={{
            '@context': 'https://schema.org',
            '@type': 'SoftwareApplication',
            name: 'Tauze ERP',
            applicationCategory: 'BusinessApplication',
            operatingSystem: 'Android, iOS, Windows, macOS',
            inLanguage: 'pt-BR',
            description: SUBTITULO,
            offers: dados.planos.map((p) => ({
              '@type': 'Offer',
              name: `Plano ${p.nome}`,
              price: p.preco.toFixed(2),
              priceCurrency: 'BRL',
            })),
          }}
        />
      )}

      {avisoAberto && (
        <div className="ini-cookies" role="dialog" aria-label="Aviso de cookies">
          <p>
            Usamos cookies de medição para entender como o site é usado
            {landing_chat_script ? ' e um chat de atendimento de outra empresa' : ''}. Se recusar, o
            site funciona igual. <a href="/privacidade">Política de privacidade</a>
          </p>
          <div>
            <button
              type="button"
              className="ini-botao ini-botao-linha"
              onClick={() => escolherCookies('essential')}
            >
              Só essenciais
            </button>
            <button type="button" className="ini-botao" onClick={() => escolherCookies('all')}>
              Aceitar
            </button>
          </div>
        </div>
      )}
    </div>
  );
};
