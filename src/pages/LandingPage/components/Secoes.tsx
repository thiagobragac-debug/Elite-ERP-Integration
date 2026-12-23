import React from 'react';
import { useSystemSettings } from '../../../contexts/SystemSettingsContext';
import { Icone, iconeDoModulo } from './icones';
import { CelularPesagem } from './PainelDemo';

/** Título de seção: à esquerda, com o texto de apoio ao lado. */
const Cabecalho: React.FC<{ titulo: React.ReactNode; texto?: React.ReactNode }> = ({
  titulo,
  texto,
}) => (
  <div className={`v2-cabecalho${texto ? '' : ' so-titulo'}`}>
    <h2>{titulo}</h2>
    {texto && <p>{texto}</p>}
  </div>
);

/* ── Faixa de fatos ───────────────────────────────────────────────────────── */

export const FaixaNumeros: React.FC<{ modulos: number }> = ({ modulos }) => (
  <section className="v2-faixa" aria-label="Resumo">
    <dl className="v2-faixa-grade">
      <div>
        <dt>{modulos} módulos</dt>
        <dd>integrados em um fluxo contínuo</dd>
      </div>
      <div>
        <dt>Sem redigitação</dt>
        <dd>cada operação física alimenta o financeiro</dd>
      </div>
      <div>
        <dt>14 dias de teste</dt>
        <dd>com todos os módulos, sem cartão de crédito</dd>
      </div>
      <div>
        <dt>Sem sinal</dt>
        <dd>pesagem e manejo lançados no curral</dd>
      </div>
    </dl>
  </section>
);

/* ── Módulos ──────────────────────────────────────────────────────────────── */

const MODULOS_PADRAO = [
  {
    icon: '🐄',
    title: 'Bovinocultura & GMD',
    desc: 'Animais, lotes, pesagens e GMD, reprodução, sanidade com carência de abate, pastos, confinamento e custo por @',
  },
  {
    icon: '🚜',
    title: 'Frota & Diesel',
    desc: 'Cadastro de máquinas, horímetro, abastecimentos, manutenção e ordens de serviço',
  },
  {
    icon: '🛒',
    title: 'Compras & Estoque',
    desc: 'Cotações, aprovação de compras, estoque mínimo, entrada de notas e controle por lote de validade',
  },
  {
    icon: '💰',
    title: 'Financeiro & Fluxo',
    desc: 'Contas a pagar e a receber, conciliação por extrato (OFX), fluxo de caixa, DRE e custo por @',
  },
  {
    icon: '🤝',
    title: 'Vendas & Embarques',
    desc: 'Clientes, pedidos e contratos de venda, registro de notas de saída e romaneios de embarque de animais',
  },
  {
    icon: '📈',
    title: 'Mercado',
    desc: 'Indicadores de preço, alertas, sazonalidade, ofertas dos compradores lançadas pela equipe e ponto de equilíbrio do lote',
  },
  {
    icon: '🛡️',
    title: 'Segurança & Auditoria',
    desc: 'Acessos por cargo e fazenda, log de auditoria e autenticação em dois fatores (MFA)',
  },
  {
    icon: '📊',
    title: 'BI & Relatórios',
    desc: 'Painel executivo, relatórios e exportações em PDF e Excel',
  },
  {
    icon: '🌾',
    title: 'LCDPR & Fisco',
    desc: 'Livro Caixa Digital do Produtor Rural (LCDPR) gerado a partir dos seus lançamentos',
  },
];

interface Modulo {
  icon?: string;
  title: string;
  desc: string;
}

export const useModulos = (): Modulo[] => {
  const { settings } = useSystemSettings();
  return settings.landing_features && settings.landing_features.length > 0
    ? (settings.landing_features as Modulo[])
    : MODULOS_PADRAO;
};

export const Modulos: React.FC = () => {
  const modulos = useModulos();
  return (
    <section id="modulos" className="v2-secao">
      <div className="v2-largura v2-modulos">
        <div className="v2-modulos-titulo">
          <h2>Uma plataforma para a fazenda de gado de corte.</h2>
          <p>
            Da pesagem no curral ao extrato bancário, {modulos.length} módulos integrados em um
            fluxo contínuo para a pecuária de corte.
          </p>
        </div>
        <ul className="v2-modulos-lista">
          {modulos.map((m) => {
            const icone = iconeDoModulo(m.title);
            return (
              <li key={m.title}>
                <span className="v2-modulo-icone" aria-hidden="true">
                  {icone ? <Icone nome={icone} tamanho={26} espessura={1.6} /> : m.icon}
                </span>
                <h3>{m.title}</h3>
                <p>{m.desc}</p>
              </li>
            );
          })}
        </ul>
      </div>
    </section>
  );
};

/* ── Planilha x sistema ───────────────────────────────────────────────────── */

const COMPARACAO = [
  [
    'Pesagem',
    'Anotada no curral e digitada de novo no escritório',
    'Lançada no curral, com ou sem sinal',
  ],
  [
    'Compra de animais',
    'Rebanho, estoque e financeiro em arquivos separados',
    'Alimenta o rebanho e o financeiro de uma vez',
  ],
  [
    'Custo por arroba',
    'Fechado à mão no fim do mês',
    'Sai das operações, junto com DRE e fluxo de caixa',
  ],
  ['Livro caixa (LCDPR)', 'Montado na época da declaração', 'Gerado a partir dos seus lançamentos'],
];

export const AntesDepois: React.FC = () => (
  <section className="v2-secao v2-secao-tinta">
    <div className="v2-largura">
      <Cabecalho
        titulo="Os módulos conversam entre si"
        texto="Uma compra de animais alimenta o rebanho e o financeiro, a pesagem atualiza o ganho de peso do lote e a venda gera a conta a receber."
      />
      <table className="v2-tabela">
        <thead>
          <tr>
            <th scope="col">
              <span className="v2-so-leitor">Tarefa</span>
            </th>
            <th scope="col">Na planilha</th>
            <th scope="col">No Tauze</th>
          </tr>
        </thead>
        <tbody>
          {COMPARACAO.map(([tarefa, planilha, tauze]) => (
            <tr key={tarefa}>
              <th scope="row">{tarefa}</th>
              <td data-rotulo="Na planilha">{planilha}</td>
              <td data-rotulo="No Tauze">{tauze}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  </section>
);

/* ── Fluxo ────────────────────────────────────────────────────────────────── */

const PASSOS = [
  ['Campo', 'Pesagens, manejos, abastecimentos e movimentos de animais registrados no celular'],
  ['ERP', 'Dados organizados por módulo: estoque, frota, bovinocultura, compras e vendas'],
  ['Financeiro', 'DRE, fluxo de caixa e contas gerados automaticamente a partir das operações'],
  ['Indicadores', 'Painel executivo, alertas de manejo e indicadores de desempenho do rebanho'],
];

export const Fluxo: React.FC = () => (
  <section id="fluxo" className="v2-secao">
    <div className="v2-largura">
      <Cabecalho
        titulo="Do campo ao balanço em um único fluxo"
        texto="Cada operação física alimenta automaticamente o financeiro. Sem redigitação."
      />
      <ol className="v2-fluxo">
        {PASSOS.map(([rotulo, desc], i) => (
          <li key={rotulo}>
            <span className="v2-fluxo-numero">{String(i + 1).padStart(2, '0')}</span>
            <h3>{rotulo}</h3>
            <p>{desc}</p>
          </li>
        ))}
      </ol>
    </div>
  </section>
);

/* ── Por que o Tauze ──────────────────────────────────────────────────────── */

export const PorQue: React.FC = () => (
  <section className="v2-secao v2-secao-tinta">
    <div className="v2-largura v2-porque">
      <div className="v2-porque-celular">
        <CelularPesagem />
      </div>
      <div>
        <h2>Construído por quem conhece o campo de perto</h2>
        <p className="v2-porque-texto">
          A maioria dos ERPs foi criada para indústrias urbanas e adaptada ao agro com gambiarras. O
          Tauze nasceu para a pecuária, com lotes, pastos, carência de abate e custo por arroba no
          coração do sistema.
        </p>
        <dl className="v2-razoes">
          {[
            [
              'Lançamentos no curral sem sinal',
              'Pesagem em lote, manejo sanitário, trato e remanejamento ficam na fila do aparelho e sincronizam ao voltar à rede.',
            ],
            [
              'Suporte em português real',
              'Time de suporte brasileiro, com conhecimento do dia a dia do produtor rural.',
            ],
            [
              'Sem telas desnecessárias',
              'Os lançamentos de campo funcionam no celular ou tablet; financeiro e relatórios ficam melhores no computador.',
            ],
          ].map(([t, d]) => (
            <div key={t}>
              <dt>{t}</dt>
              <dd>{d}</dd>
            </div>
          ))}
        </dl>
      </div>
    </div>
    <ul className="v2-largura v2-vantagens">
      {[
        [
          'planilha',
          'Importação do rebanho',
          'Traga seus animais de planilha e comece a lançar no mesmo dia',
        ],
        [
          'cadeado',
          'Seus dados são seus',
          'Exportação dos seus dados em PDF e Excel quando quiser',
        ],
        [
          'celular',
          'Instala no celular',
          'Aplicativo web (PWA) para Android e iPhone, sem custo adicional. Balança e bastão por Bluetooth, só no Android ou no computador',
        ],
        ['suporte', 'Suporte humano', 'Atendimento humano por WhatsApp em horário comercial'],
      ].map(([icone, t, d]) => (
        <li key={t}>
          <Icone nome={icone} tamanho={24} espessura={1.6} />
          <h3>{t}</h3>
          <p>{d}</p>
        </li>
      ))}
    </ul>
  </section>
);

/* ── Demonstração em vídeo ou imagem (quando o admin escolhe uma das duas) ── */

/** Aceita só link do YouTube ou Vimeo (ou o iframe colado do admin) e devolve a URL de incorporação. */
export const urlVideoSegura = (bruto: string | null | undefined): string | null => {
  if (!bruto) {
    return null;
  }
  const yt = bruto.match(/(?:youtube\.com\/(?:embed\/|watch\?v=)|youtu\.be\/)([\w-]{6,})/);
  if (yt) {
    return `https://www.youtube.com/embed/${yt[1]}`;
  }
  const vm = bruto.match(/vimeo\.com\/(?:video\/)?(\d+)/);
  return vm ? `https://player.vimeo.com/video/${vm[1]}` : null;
};

export const DemoMidia: React.FC<{ video?: string | null; imagem?: string | null }> = ({
  video,
  imagem,
}) => (
  <section id="demo" className="v2-secao v2-secao-tinta">
    <div className="v2-largura">
      <Cabecalho titulo={video ? 'Conheça o sistema em ação' : 'Interface moderna e intuitiva'} />
      <div className="v2-moldura">
        {video ? (
          <div className="v2-video">
            <iframe
              src={video}
              title="Demonstração em vídeo"
              allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture"
              allowFullScreen
              loading="lazy"
            />
          </div>
        ) : (
          <img
            src={imagem ?? undefined}
            alt="Captura de tela do sistema"
            loading="lazy"
            decoding="async"
          />
        )}
      </div>
    </div>
  </section>
);
