import React, { useEffect, useState } from 'react';
import { Icone } from './icones';
import { movimentoReduzido, useContagem } from '../hooks/useAnimacoes';

/* Painel ilustrativo do topo. Todos os números são de exemplo (o selo no topo do painel avisa). */

const VISOES = [
  { id: 'comando', rotulo: 'Centro de Comando', icone: 'painel' },
  { id: 'rebanho', rotulo: 'Rebanho', icone: 'boi' },
  { id: 'financeiro', rotulo: 'Financeiro', icone: 'financeiro' },
  { id: 'frota', rotulo: 'Frota e diesel', icone: 'trator' },
] as const;

type Visao = (typeof VISOES)[number]['id'];

const fmt = (n: number, casas = 0) =>
  n.toLocaleString('pt-BR', { minimumFractionDigits: casas, maximumFractionDigits: casas });

const Indicador: React.FC<{
  rotulo: string;
  alvo: number;
  casas?: number;
  prefixo?: string;
  sufixo?: string;
  nota: string;
  alerta?: boolean;
}> = ({ rotulo, alvo, casas = 0, prefixo = '', sufixo = '', nota, alerta }) => {
  const v = useContagem(alvo, true);
  return (
    <div className="v2p-bloco">
      <div className="v2p-rotulo">{rotulo}</div>
      <div className="v2p-valor">
        {prefixo}
        {fmt(v, casas)}
        {sufixo && <small> {sufixo}</small>}
      </div>
      <div className={`v2p-nota${alerta ? ' alerta' : ''}`}>{nota}</div>
    </div>
  );
};

const VisaoComando: React.FC = () => (
  <>
    <div className="v2p-grade4">
      <Indicador rotulo="Rebanho ativo" alvo={1248} sufixo="cab." nota="+36 no mês" />
      <Indicador
        rotulo="GMD médio"
        alvo={0.92}
        casas={2}
        sufixo="kg/dia"
        nota="+0,07 vs. mês anterior"
      />
      <Indicador
        rotulo="Custo por arroba"
        alvo={212.4}
        casas={2}
        prefixo="R$ "
        nota="Meta R$ 205,00"
        alerta
      />
      <Indicador rotulo="Saldo de caixa" alvo={84300} prefixo="R$ " nota="A receber R$ 126 mil" />
    </div>
    <div className="v2p-linha2">
      <div className="v2p-bloco v2p-grafico">
        <div className="v2p-cab">
          <strong>Ganho de peso por lote</strong>
          <span>kg/dia · 6 meses</span>
        </div>
        <svg viewBox="0 0 520 170" aria-hidden="true">
          <defs>
            <linearGradient id="v2p-area" x1="0" y1="0" x2="0" y2="1">
              <stop offset="0" stopColor="#00b865" stopOpacity="0.45" />
              <stop offset="1" stopColor="#00b865" stopOpacity="0" />
            </linearGradient>
          </defs>
          <g stroke="rgba(255,255,255,.07)">
            <path d="M0 30H520M0 70H520M0 110H520M0 150H520" />
          </g>
          <path
            className="v2p-area"
            d="M0 120 C60 112 90 96 130 92 S220 70 260 74 S350 44 400 40 S480 26 520 20 V150 H0Z"
            fill="url(#v2p-area)"
          />
          <path
            className="v2p-tracado"
            pathLength={1}
            d="M0 120 C60 112 90 96 130 92 S220 70 260 74 S350 44 400 40 S480 26 520 20"
            fill="none"
            stroke="#00b865"
            strokeWidth="3"
          />
          <path
            className="v2p-tracado atraso"
            pathLength={1}
            d="M0 134 C70 130 100 122 150 118 S240 108 280 100 S380 86 420 84 S490 72 520 70"
            fill="none"
            stroke="#f59e0b"
            strokeWidth="2.5"
          />
          <circle className="v2p-ponto" cx="400" cy="40" r="5" />
          <g fontSize="11" fill="#94a3b8">
            {['jul', 'ago', 'set', 'out', 'nov', 'dez'].map((m, i) => (
              <text key={m} x={i === 5 ? 496 : i * 100} y="166">
                {m}
              </text>
            ))}
          </g>
        </svg>
        <div className="v2p-legenda">
          <span>
            <i style={{ background: '#00b865' }} />
            Confinamento
          </span>
          <span>
            <i style={{ background: '#f59e0b' }} />
            Pasto
          </span>
        </div>
      </div>
      <div className="v2p-bloco v2p-alertas">
        <strong>Alertas de hoje</strong>
        {[
          ['#f59e0b', 'Carência de abate', 'Lote 3 libera em 6 dias'],
          ['#ef6b5e', 'Estoque mínimo', 'Sal mineral abaixo do mínimo'],
          ['#00b865', 'Manutenção', 'Trator 04 chega a 250 h'],
          ['#6ea8ff', 'Contas a pagar', '3 títulos vencem esta semana'],
        ].map(([cor, t, d], i) => (
          <div key={t} className="v2p-alerta" style={{ animationDelay: `${0.25 + i * 0.15}s` }}>
            <i style={{ background: cor }} />
            <p>
              <b>{t}</b>
              {d}
            </p>
          </div>
        ))}
      </div>
    </div>
  </>
);

const VisaoRebanho: React.FC = () => (
  <>
    <div className="v2p-grade3">
      <Indicador rotulo="Lote Confinamento 02" alvo={186} sufixo="cab." nota="Entrada em 12/09" />
      <Indicador rotulo="Peso médio" alvo={471} sufixo="kg" nota="+38 kg em 30 dias" />
      <Indicador rotulo="GMD do lote" alvo={1.18} casas={2} sufixo="kg/dia" nota="Acima da meta" />
    </div>
    <div className="v2p-bloco">
      <div className="v2p-cab">
        <strong>Última pesagem</strong>
        <span>brinco · peso · GMD</span>
      </div>
      {[
        ['BR-212', 'Nelore · macho', '482,4 kg', 1.22],
        ['BR-213', 'Nelore · macho', '467,0 kg', 1.08],
        ['BR-214', 'Angus x Nelore', '495,8 kg', 1.31],
        ['BR-215', 'Nelore · macho', '458,2 kg', 0.84],
        ['BR-216', 'Nelore · macho', '473,6 kg', 1.15],
      ].map(([brinco, raca, peso, gmd], i) => (
        <div key={brinco} className="v2p-animal">
          <b>{brinco}</b>
          <span className="v2p-raca">{raca}</span>
          <span>{peso}</span>
          <span className="v2p-barra">
            <i
              style={{
                width: `${(Number(gmd) / 1.4) * 100}%`,
                animationDelay: `${i * 0.1}s`,
                background: Number(gmd) < 1 ? '#f59e0b' : '#00b865',
              }}
            />
          </span>
          <span className={Number(gmd) < 1 ? 'v2p-ambar' : 'v2p-verde'}>
            +{fmt(Number(gmd), 2)}
          </span>
        </div>
      ))}
    </div>
  </>
);

const VisaoFinanceiro: React.FC = () => (
  <>
    <div className="v2p-grade3">
      <Indicador rotulo="A receber" alvo={126000} prefixo="R$ " nota="8 títulos em aberto" />
      <Indicador rotulo="A pagar" alvo={58400} prefixo="R$ " nota="3 vencem esta semana" alerta />
      <Indicador rotulo="Resultado do período" alvo={96750} prefixo="R$ " nota="DRE do semestre" />
    </div>
    <div className="v2p-bloco">
      <div className="v2p-cab">
        <strong>Fluxo de caixa</strong>
        <span>entradas e saídas · 6 meses</span>
      </div>
      <div className="v2p-colunas">
        {[
          [62, 48],
          [45, 52],
          [70, 50],
          [58, 44],
          [88, 56],
          [96, 60],
        ].map(([e, s], i) => (
          <div key={i}>
            <i style={{ height: `${e}%`, animationDelay: `${i * 0.08}s` }} />
            <i
              className="saida"
              style={{ height: `${s}%`, animationDelay: `${i * 0.08 + 0.04}s` }}
            />
          </div>
        ))}
      </div>
      <div className="v2p-animal simples">
        <span>Receita de venda de animais</span>
        <b className="v2p-verde">R$ 412.000</b>
      </div>
      <div className="v2p-animal simples">
        <span>Nutrição e insumos</span>
        <b className="v2p-vermelho">R$ 168.400</b>
      </div>
    </div>
  </>
);

const VisaoFrota: React.FC = () => (
  <>
    <div className="v2p-grade3">
      <Indicador rotulo="Diesel no mês" alvo={3180} sufixo="L" nota="14,8 L/h em média" />
      <Indicador rotulo="Custo-hora médio" alvo={96.4} casas={2} prefixo="R$ " nota="12 máquinas" />
      <Indicador rotulo="Ordens de serviço" alvo={4} nota="1 aguardando peça" alerta />
    </div>
    <div className="v2p-bloco">
      <div className="v2p-cab">
        <strong>Próximas revisões</strong>
        <span>por horímetro</span>
      </div>
      {[
        ['Trator 04', '4.236 h', 92, 'Revisão em 14 h'],
        ['Pá carregadeira 01', '2.910 h', 48, 'Revisão em 130 h'],
        ['Caminhão boiadeiro', '186.400 km', 30, 'Revisão em 3.600 km'],
        ['Trator 02', '5.102 h', 66, 'Revisão em 85 h'],
      ].map(([nome, leitura, pct, nota], i) => (
        <div key={nome} className="v2p-maquina">
          <div>
            <b>{nome}</b>
            <span>{leitura}</span>
          </div>
          <span className="v2p-barra larga">
            <i
              style={{
                width: `${pct}%`,
                animationDelay: `${i * 0.1}s`,
                background: Number(pct) > 85 ? '#f59e0b' : '#00b865',
              }}
            />
          </span>
          <small>{nota}</small>
        </div>
      ))}
    </div>
  </>
);

export const PainelDemo: React.FC = () => {
  const [visao, setVisao] = useState<Visao>('comando');
  const [automatico, setAutomatico] = useState(true);
  const [pausado, setPausado] = useState(false);

  // troca de tela sozinho até a pessoa clicar em uma aba
  useEffect(() => {
    if (!automatico || pausado || movimentoReduzido()) {
      return;
    }
    const t = setInterval(() => {
      setVisao((v) => {
        const i = VISOES.findIndex((x) => x.id === v);
        return VISOES[(i + 1) % VISOES.length].id;
      });
    }, 6500);
    return () => clearInterval(t);
  }, [automatico, pausado]);

  return (
    <div
      className="v2-painel"
      onMouseEnter={() => setPausado(true)}
      onMouseLeave={() => setPausado(false)}
    >
      <div className="v2p-barra-topo">
        <strong>Fazenda Santa Luzia</strong>
        <span>dezembro · todas as fazendas</span>
        <span className="v2p-selo">Dados de exemplo</span>
      </div>
      <div className="v2p-corpo">
        <div className="v2p-lateral" role="tablist" aria-label="Telas de exemplo do sistema">
          {VISOES.map((v) => (
            <button
              key={v.id}
              type="button"
              role="tab"
              aria-selected={visao === v.id}
              className={visao === v.id ? 'ativo' : ''}
              onClick={() => {
                setAutomatico(false);
                setVisao(v.id);
              }}
            >
              <Icone nome={v.icone} tamanho={16} espessura={2} />
              <span>{v.rotulo}</span>
            </button>
          ))}
          {automatico && !pausado && <div key={visao} className="v2p-progresso" />}
        </div>
        <div key={visao} className="v2p-conteudo" role="tabpanel">
          {visao === 'comando' && <VisaoComando />}
          {visao === 'rebanho' && <VisaoRebanho />}
          {visao === 'financeiro' && <VisaoFinanceiro />}
          {visao === 'frota' && <VisaoFrota />}
        </div>
      </div>
    </div>
  );
};

const ANIMAIS = [
  ['BR-212', '+1,22 kg/dia', '482,4'],
  ['BR-213', '+1,08 kg/dia', '467,0'],
  ['BR-214', '+1,31 kg/dia', '495,8'],
  ['BR-215', '+0,84 kg/dia', '458,2'],
] as const;

/** Celular com a pesagem em lote sem sinal: pesa, enfileira e sincroniza em ciclo. */
export const CelularPesagem: React.FC<{ compacto?: boolean }> = ({ compacto }) => {
  // 0 a 3: pesando; 4: sincronizando; 5: sincronizado
  const [passo, setPasso] = useState(() => (movimentoReduzido() ? 2 : 0));
  useEffect(() => {
    if (movimentoReduzido()) {
      return;
    }
    const t = setInterval(() => setPasso((p) => (p + 1) % 6), 1900);
    return () => clearInterval(t);
  }, []);

  const pesados = Math.min(passo + 1, ANIMAIS.length);
  const visiveis = ANIMAIS.slice(Math.max(0, pesados - 3), pesados);
  const estado = passo === 4 ? 'Sincronizando' : passo === 5 ? 'Sincronizado' : 'Sem sinal';

  return (
    <div className={`v2-celular${compacto ? ' compacto' : ''}`} aria-hidden="true">
      <div className="v2c-topo">
        <strong>Pesagem em lote</strong>
        <span className={`v2c-estado e${passo >= 4 ? passo : 0}`}>{estado}</span>
      </div>
      <p className="v2c-sub">Lote Pasto B · exemplo</p>
      <div className="v2c-lista">
        {visiveis.map(([brinco, gmd, peso]) => (
          <div key={brinco} className="v2c-animal">
            <div>
              <b>{brinco}</b>
              <span>GMD {gmd}</span>
            </div>
            <em>{peso} kg</em>
          </div>
        ))}
      </div>
      <p className="v2c-fila">
        {passo === 5
          ? 'Tudo enviado ao escritório'
          : passo === 4
            ? `Enviando ${pesados} pesagens…`
            : `${pesados} ${pesados === 1 ? 'pesagem' : 'pesagens'} na fila do aparelho`}
      </p>
      <div className="v2c-botao">Ler próximo brinco</div>
    </div>
  );
};
