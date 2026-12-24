import { quantos } from '../../../lib/concordar';
import React, { useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { useQuery } from '@tanstack/react-query';
import { AlertCircle, Scale } from 'lucide-react';
import { supabase } from '../../../lib/supabase';
import { useTenant } from '../../../contexts/TenantContext';
import { usePermissions } from '../../../hooks/usePermissions';
import { useParametrosPecuaria } from '../../../hooks/useParametrosPecuaria';
import { dataBR, diasDesde, formatarCotacao, lerNumeroBR } from '../../../lib/marketIndicators';
import { AVISO_SEM_BASE, descreverPrecoPraca, type PrecoPraca } from '../../../lib/precoPraca';
import {
  DESPESA_VENDA_PADRAO_PCT,
  equilibrioHoje,
  precoBrutoParaLiquido,
  receitaLiquidaArroba,
  simularSegurar,
} from '../../../lib/pontoEquilibrio';
import './RelacaoTrocaPanel.css';

/** O que `mercado_ponto_equilibrio` devolve: o custo vem do mesmo motor do resultado do lote (PCT-15). */
interface Equilibrio {
  sem_permissao?: boolean;
  animais_total: number;
  animais_na_base: number;
  /** soma dos dias de cada animal na base do custo/dia (MER-12); ausente até a migration 20270317130000 */
  cabeca_dias?: number | null;
  custo_total: number;
  /** D-06: custo dos animais que morreram/foram descartados, absorvido pelos que ficaram. */
  custo_perdas: number;
  animais_perdas: number;
  custo_confinamento: number;
  arrobas_carcaca: number;
  custo_arroba_produzida: number | null;
  arrobas_produzidas: number | null;
  custo_cabeca_dia: number | null;
  custo_fixo_cab_dia: number;
  custo_fixo_parametro: number;
  gmd_30d: number | null;
  peso_medio: number | null;
  data_peso_mais_antiga: string | null;
  animais_sem_pesagem: number;
  despesa_venda_pct: number | null;
  frete_venda_arroba: number | null;
  preco: PrecoPraca;
}

interface LoteOpcao {
  lote_id: string;
  nome: string;
  cabecas: number;
  peso_medio: number | null;
}

const FAZENDA_INTEIRA = 'FAZENDA';
/** Pesagem mais velha que isso já não diz quantas arrobas há no lote. */
const LIMITE_PESAGEM_DIAS = 60;

const num = (n: number, casas = 1) =>
  n.toLocaleString('pt-BR', { minimumFractionDigits: casas, maximumFractionDigits: casas });
const sinal = (n: number) => `${n >= 0 ? '+' : '−'}${formatarCotacao(Math.abs(n))}`;
const fmtCampo = (n: number | null | undefined, casas = 2) =>
  n === null || n === undefined ? '' : Number(n).toFixed(casas).replace('.', ',');
const cor = (n: number) => (n >= 0 ? '#059669' : '#dc2626');

/**
 * Ponto de equilíbrio do lote (MER-03): a que preço ele empata, quanto sobra por @ no preço da praça depois
 * das despesas de venda, e a conta de "vender agora ou segurar". Só aparece para quem lê o Financeiro.
 */
export const PontoEquilibrioPanel: React.FC = () => {
  const { activeTenantId, activeFarmId, isGlobalMode } = useTenant();
  const { can } = usePermissions();
  const { rendimentoCarcacaPct } = useParametrosPecuaria();
  const fazenda = isGlobalMode ? null : activeFarmId;
  const ligado = can('financeiro', 'read') && !!activeTenantId && (isGlobalMode || !!activeFarmId);

  // ?lote=ID vem do botão "Venda projetada" da tela de Lotes (MER-13)
  const [searchParams] = useSearchParams();
  const [escolha, setEscolha] = useState<string | null>(searchParams.get('lote'));
  // null = ainda não digitou: vale a sugestão que vem do servidor
  const [despesaEd, setDespesaEd] = useState<string | null>(null);
  const [freteEd, setFreteEd] = useState<string | null>(null);
  const [quebraEd, setQuebraEd] = useState<string | null>(null);
  const [fixoEd, setFixoEd] = useState<string | null>(null);
  const [fixoDia, setFixoDia] = useState(0); // só vai ao servidor quando o campo perde o foco
  const [gmdEd, setGmdEd] = useState<string | null>(null);
  const [custoDiaEd, setCustoDiaEd] = useState<string | null>(null);
  const [diasTxt, setDiasTxt] = useState('30');

  const { data: lotes, isFetched: lotesLidos } = useQuery({
    queryKey: ['market', 'equilibrio_lotes', activeTenantId, fazenda],
    enabled: ligado,
    staleTime: 10 * 60 * 1000,
    queryFn: async (): Promise<LoteOpcao[]> => {
      const { data, error } = await supabase.rpc('mercado_lotes_equilibrio', {
        p_tenant_id: activeTenantId,
        p_fazenda_id: fazenda,
      });
      if (error) {
        throw error;
      }
      return data ?? [];
    },
  });

  // padrão: o lote mais pesado, o mais perto da venda; trocar de fazenda descarta lote que não é dela
  const vale = escolha === FAZENDA_INTEIRA || !!lotes?.some((l) => l.lote_id === escolha);
  const alvo = escolha && vale ? escolha : (lotes?.[0]?.lote_id ?? FAZENDA_INTEIRA);
  const loteId = alvo === FAZENDA_INTEIRA ? null : alvo;

  const { data: e, isError } = useQuery({
    queryKey: [
      'market',
      'equilibrio',
      activeTenantId,
      fazenda,
      loteId,
      rendimentoCarcacaPct,
      fixoDia,
    ],
    enabled: ligado && lotesLidos,
    staleTime: 10 * 60 * 1000,
    retry: 1,
    placeholderData: (anterior) => anterior,
    queryFn: async (): Promise<Equilibrio> => {
      const { data, error } = await supabase.rpc('mercado_ponto_equilibrio', {
        p_tenant_id: activeTenantId,
        p_fazenda_id: fazenda,
        p_lote_id: loteId,
        p_rendimento_pct: rendimentoCarcacaPct,
        p_custo_fixo_dia: fixoDia,
      });
      if (error) {
        throw error;
      }
      return data as Equilibrio;
    },
  });

  if (!ligado) {
    return null;
  }
  if (isError) {
    return (
      <section className="intelligence-panel premium-card" role="status">
        <p style={{ margin: 0 }}>
          Ponto de equilíbrio: não foi possível carregar agora. Tente de novo em instantes.
        </p>
      </section>
    );
  }
  if (!e) {
    return null;
  }
  if (e.sem_permissao) {
    return (
      <section className="intelligence-panel premium-card" role="status">
        <p style={{ margin: 0 }}>
          Ponto de equilíbrio: seu perfil não vê custos, por isso o painel não é mostrado.
        </p>
      </section>
    );
  }
  if (Number(e.animais_total) === 0) {
    return (
      <section className="intelligence-panel premium-card" role="status">
        <p style={{ margin: 0 }}>
          Ponto de equilíbrio: não há animais com custo e peso nesta fazenda.
        </p>
      </section>
    );
  }

  const trocarLote = (v: string) => {
    setEscolha(v);
    setGmdEd(null);
    setCustoDiaEd(null);
  };

  const preco = e.preco.valor === null ? null : Number(e.preco.valor);
  const base = {
    custoTotal: Number(e.custo_total) + Number(e.custo_perdas) + Number(e.custo_confinamento),
    arrobasCarcaca: Number(e.arrobas_carcaca),
    animais: Number(e.animais_na_base),
  };

  const despesaTxt = despesaEd ?? fmtCampo(e.despesa_venda_pct ?? DESPESA_VENDA_PADRAO_PCT);
  const freteTxt = freteEd ?? fmtCampo(e.frete_venda_arroba ?? 0);
  const despesa = lerNumeroBR(despesaTxt);
  const frete = lerNumeroBR(freteTxt);
  const quebraTxt = quebraEd ?? fmtCampo(0);
  const quebra = lerNumeroBR(quebraTxt);
  const vendaOk = despesa >= 0 && despesa < 100 && frete >= 0 && quebra >= 0 && quebra < 30;

  const liquido =
    preco !== null && vendaOk ? receitaLiquidaArroba(preco, despesa, frete, quebra) : null;
  const hoje = liquido !== null ? equilibrioHoje(base, liquido) : null;

  // lote sem trato nem manejo lançado não custa zero: falta lançar
  const custoProduzida =
    Number(e.custo_arroba_produzida) > 0 ? Number(e.custo_arroba_produzida) : null;

  // custo do dia = custo médio por cabeça/dia, sem a compra, mais o fixo digitado acima do parâmetro
  const custoDiaSugerido = !(Number(e.custo_cabeca_dia) > 0)
    ? null
    : Number(e.custo_cabeca_dia) +
      Math.max(Number(e.custo_fixo_cab_dia) - Number(e.custo_fixo_parametro), 0);
  const diasMedios =
    Number(e.cabeca_dias) > 0 && Number(e.animais_na_base) > 0
      ? Number(e.cabeca_dias) / Number(e.animais_na_base)
      : null;
  const gmdSugerido = Number(e.gmd_30d) > 0 ? Number(e.gmd_30d) : null;
  const gmdTxt = gmdEd ?? fmtCampo(gmdSugerido);
  const custoDiaTxt = custoDiaEd ?? fmtCampo(custoDiaSugerido);
  const gmd = lerNumeroBR(gmdTxt);
  const custoDia = lerNumeroBR(custoDiaTxt);
  const dias = lerNumeroBR(diasTxt);
  const segurar =
    liquido !== null && gmd > 0 && gmd < 3 && custoDia >= 0 && dias > 0 && dias <= 365
      ? simularSegurar(base, {
          precoArroba: liquido,
          gmdKg: gmd,
          custoDiaCabeca: custoDia,
          rendimentoPct: rendimentoCarcacaPct,
          dias,
        })
      : null;

  const perdas = Number(e.animais_perdas);
  const semPesagem = Number(e.animais_sem_pesagem);
  const idadePeso = diasDesde(e.data_peso_mais_antiga);
  const loteDoLink = searchParams.get('lote');
  const avisos = [
    loteDoLink !== null &&
      lotesLidos &&
      loteId !== loteDoLink &&
      'O lote escolhido não tem animais com custo e peso para esta conta: mostrando outra visão.',
    loteId === null &&
      'Fazenda inteira: inclui todas as categorias (vacas, bezerros, touros e bois).',
    e.preco.origem === 'INDICADOR_SP_SEM_BASE' && AVISO_SEM_BASE,
    idadePeso !== null &&
      idadePeso > LIMITE_PESAGEM_DIAS &&
      `Há animal pesado pela última vez em ${dataBR(e.data_peso_mais_antiga)} (há ${quantos(idadePeso, 'dia', 'dias')}). Pese antes de decidir a venda.`,
    semPesagem > 0 &&
      `${semPesagem} ${semPesagem === 1 ? 'animal nunca foi pesado' : 'animais nunca foram pesados'}: vale o peso do cadastro.`,
    Number(e.animais_na_base) > 0 &&
      Number(e.animais_na_base) < Number(e.animais_total) &&
      `A conta usa ${e.animais_na_base} de ${e.animais_total} animais: os outros estão sem custo ou sem peso.`,
  ].filter((a): a is string => !!a);

  return (
    <section className="intelligence-panel premium-card rtp">
      <div className="rtp-head">
        <div className="title-info">
          <Scale size={20} className="text-brand" />
          <div>
            <h3>Ponto de equilíbrio</h3>
            <p>
              Custo registrado até hoje contra o que a praça paga, já descontadas as despesas da
              venda
              {perdas > 0 &&
                ` · inclui ${formatarCotacao(Number(e.custo_perdas))} de perdas (${perdas} ${perdas === 1 ? 'cabeça' : 'cabeças'})`}
            </p>
          </div>
        </div>
        <label className="rtp-peso">
          Lote
          <select
            className="market-select-tauze"
            style={{ maxWidth: 320 }}
            value={alvo}
            onChange={(ev) => trocarLote(ev.target.value)}
          >
            {(lotes ?? []).map((l) => (
              <option key={l.lote_id} value={l.lote_id}>
                {l.nome} · {l.cabecas} cab.
                {l.peso_medio ? ` · ${num(Number(l.peso_medio), 0)} kg` : ''}
              </option>
            ))}
            <option value={FAZENDA_INTEIRA}>Fazenda inteira</option>
          </select>
        </label>
      </div>

      {avisos.map((a) => (
        <div
          key={a}
          role="status"
          style={{ display: 'flex', gap: 8, marginBottom: 10, fontSize: '0.84rem' }}
        >
          <AlertCircle size={16} color="#d97706" style={{ flex: 'none', marginTop: 2 }} />
          <span>{a}</span>
        </div>
      ))}

      <div className="rtp-grid">
        <div className="rtp-card">
          <div className="rtp-nome">Preço de equilíbrio</div>
          {hoje ? (
            <>
              <div className="rtp-valor">
                {formatarCotacao(hoje.custoArroba)} <span>por @</span>
              </div>
              <div className="rtp-linha">
                A praça paga {formatarCotacao(preco)}; depois das despesas sobram{' '}
                {formatarCotacao(liquido)} por @.
              </div>
              <div className="rtp-leitura" style={{ color: cor(hoje.margemArroba) }}>
                {hoje.margemArroba >= 0 ? 'Margem de ' : 'Prejuízo de '}
                {formatarCotacao(Math.abs(hoje.margemArroba))} por @ ·{' '}
                {sinal(hoje.margemCabecaHoje)} por cabeça
              </div>
              <div className="rtp-linha" style={{ marginTop: 8 }}>
                Para empatar, venda a partir de{' '}
                <strong>
                  {formatarCotacao(precoBrutoParaLiquido(hoje.custoArroba, despesa, frete, quebra))}
                </strong>
                .
              </div>
              <div className="rtp-fonte">
                Animal médio: {num(hoje.arrobasCabeca)} @ de carcaça (
                {e.peso_medio ? `${num(Number(e.peso_medio), 0)} kg, ` : ''}rendimento{' '}
                {num(rendimentoCarcacaPct, 0)}%) · custo {formatarCotacao(hoje.custoCabeca)}
                {idadePeso !== null && ` · pesos desde ${dataBR(e.data_peso_mais_antiga)}`}
              </div>
              <div className="rtp-fonte">{descreverPrecoPraca(e.preco)}</div>
            </>
          ) : (
            <div className="rtp-linha" style={{ marginTop: 8 }}>
              {preco === null
                ? descreverPrecoPraca(e.preco)
                : !vendaOk
                  ? 'Confira a despesa de venda (menos de 100%), o frete e a quebra (menos de 30%).'
                  : 'Nenhum animal daqui tem peso e custo registrados. Lance a compra, o trato ou a pesagem para ver a conta.'}
            </div>
          )}
        </div>

        <div className="rtp-card">
          <div className="rtp-nome">Custo da @ produzida</div>
          <div className="rtp-valor">
            {custoProduzida === null ? (
              '—'
            ) : (
              <>
                {formatarCotacao(custoProduzida)} <span>por @</span>
              </>
            )}
          </div>
          <div className="rtp-linha">
            {custoProduzida === null
              ? Number(e.arrobas_produzidas) > 0
                ? 'Nenhum trato, sanidade ou outro custo lançado desde a entrada.'
                : 'Ainda não há arroba ganha para calcular.'
              : `Custo desde a entrada, sem a compra, dividido por ${num(Number(e.arrobas_produzidas))} @ ganhas.`}
          </div>
          <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', marginTop: 14 }}>
            <Mini rotulo="Despesa venda (%)" valor={despesaTxt} onChange={setDespesaEd} ph="1,50" />
            <Mini rotulo="Frete (R$/@)" valor={freteTxt} onChange={setFreteEd} ph="0,00" />
            <Mini rotulo="Quebra embarque (%)" valor={quebraTxt} onChange={setQuebraEd} ph="0,00" />
            <Mini
              rotulo="Fixo cab./dia (R$)"
              valor={fixoEd ?? fmtCampo(e.custo_fixo_cab_dia)}
              onChange={setFixoEd}
              onSair={() => {
                if (fixoEd !== null) {
                  const v = lerNumeroBR(fixoEd);
                  setFixoDia(v >= 0 && v <= 1000 ? v : 0);
                  setFixoEd(null);
                }
              }}
              ph="0,00"
            />
          </div>
          <div className="rtp-fonte" style={{ marginTop: 8 }}>
            Despesa de venda: o parâmetro de Configurações › Bovinocultura (padrão 1,5%; confirme
            com o contador). O valor digitado aqui só vale nesta tela.{' '}
            {e.frete_venda_arroba === null
              ? 'Frete: não há frete de venda com peso nos últimos 12 meses.'
              : 'Frete: média dos seus fretes de venda em 12 meses.'}{' '}
            Fixo: mão de obra, arrendamento e estrutura
            {Number(e.custo_fixo_parametro) > 0
              ? `; o mínimo é o dos parâmetros (${formatarCotacao(Number(e.custo_fixo_parametro))}).`
              : '.'}
          </div>
        </div>

        {hoje && (
          <div className="rtp-card">
            <div className="rtp-nome">Vender agora ou segurar?</div>
            <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', margin: '8px 0 12px' }}>
              <Mini rotulo="GMD (kg/dia)" valor={gmdTxt} onChange={setGmdEd} ph="0,9" />
              <Mini
                rotulo="Custo/dia (R$)"
                valor={custoDiaTxt}
                onChange={setCustoDiaEd}
                ph="12,00"
              />
              <Mini rotulo="Dias" valor={diasTxt} onChange={setDiasTxt} ph="30" />
            </div>
            {segurar ? (
              <>
                <div className="rtp-leitura" style={{ color: cor(segurar.ganhoDia), marginTop: 0 }}>
                  Cada dia a mais {segurar.ganhoDia >= 0 ? 'rende' : 'custa'}{' '}
                  {formatarCotacao(Math.abs(segurar.ganhoDia))} por cabeça
                </div>
                <div className="rtp-linha">
                  Em {quantos(num(dias, 0), 'dia', 'dias')}: {num(segurar.arrobasFinal)} @ ·
                  resultado <strong>{sinal(segurar.margemFinalCabeca)}</strong> (
                  {sinal(segurar.diferencaVsHoje)} contra vender hoje)
                </div>
                {segurar.precoMinimoParaSegurar !== null && (
                  <div className="rtp-fonte">
                    Só compensa segurar com a @ acima de{' '}
                    {formatarCotacao(
                      precoBrutoParaLiquido(segurar.precoMinimoParaSegurar, despesa, frete, quebra)
                    )}
                    . Preço da @ mantido constante; quebra no embarque conforme o campo acima.
                  </div>
                )}
              </>
            ) : (
              <div className="rtp-fonte">
                Informe o ganho de peso (GMD) e o custo diário por cabeça para comparar.
              </div>
            )}
            <div className="rtp-fonte" style={{ marginTop: 8 }}>
              {gmdEd === null && gmdSugerido !== null && 'GMD das pesagens dos últimos 30 dias. '}
              {custoDiaEd === null &&
                custoDiaSugerido !== null &&
                `Custo/dia médio por cabeça desde a entrada, sem a compra, com base em ${e.animais_na_base} ${Number(e.animais_na_base) === 1 ? 'animal' : 'animais'}${diasMedios !== null ? ` e ${num(diasMedios, 0)} ${Math.round(diasMedios) === 1 ? 'dia' : 'dias'} de casa em média` : ''}.`}
            </div>
          </div>
        )}
      </div>
    </section>
  );
};

const Mini: React.FC<{
  rotulo: string;
  valor: string;
  onChange: (v: string) => void;
  onSair?: () => void;
  ph: string;
}> = ({ rotulo, valor, onChange, onSair, ph }) => (
  <label style={{ fontSize: '0.74rem', fontWeight: 600, color: 'hsl(var(--text-muted))' }}>
    {rotulo}
    <input
      inputMode="decimal"
      placeholder={ph}
      value={valor}
      onChange={(e) => onChange(e.target.value)}
      onBlur={onSair}
      style={{
        display: 'block',
        width: 96,
        height: 34,
        marginTop: 4,
        padding: '0 10px',
        border: '1px solid hsl(var(--border))',
        borderRadius: 8,
        background: 'hsl(var(--bg-card))',
        color: 'hsl(var(--text-main))',
        fontWeight: 700,
        outline: 'none',
      }}
    />
  </label>
);
