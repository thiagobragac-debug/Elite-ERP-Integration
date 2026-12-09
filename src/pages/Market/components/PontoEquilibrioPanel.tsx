import React, { useMemo, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { Scale } from 'lucide-react';
import { supabase } from '../../../lib/supabase';
import { useTenant } from '../../../contexts/TenantContext';
import { usePermissions } from '../../../hooks/usePermissions';
import { useBoiGordoCepea } from '../../../hooks/useMarketData';
import { useParametrosPecuaria } from '../../../hooks/useParametrosPecuaria';
import { formatarCotacao, lerNumeroBR, sufixoCotacaoVelha } from '../../../lib/marketIndicators';
import { equilibrioHoje, simularSegurar } from '../../../lib/pontoEquilibrio';
import './RelacaoTrocaPanel.css';

interface Custeio {
  sem_permissao?: boolean;
  animais_total: number;
  animais_na_base: number;
  animais_sem_custo: number;
  custo_total: number;
  /** D-06: custo dos animais que morreram/foram descartados, absorvido pelos que ficaram. */
  custo_perdas?: number;
  animais_perdas?: number;
  arrobas_carcaca: number;
}

const num = (n: number, casas = 1) =>
  n.toLocaleString('pt-BR', { minimumFractionDigits: casas, maximumFractionDigits: casas });
const sinal = (n: number) => `${n >= 0 ? '+' : '−'}${formatarCotacao(Math.abs(n))}`;

/**
 * Custo registrado do rebanho (compra + nutrição + sanidade, calculado no servidor) contra a @ do
 * dia, e a conta de "vender agora ou segurar mais N dias". Só aparece para quem lê o Financeiro.
 */
export const PontoEquilibrioPanel: React.FC = () => {
  const { activeTenantId, activeFarmId, isGlobalMode } = useTenant();
  const { can } = usePermissions();
  const { rendimentoCarcacaPct } = useParametrosPecuaria();
  const { data: boi } = useBoiGordoCepea();
  const precoArroba = boi ? Number(boi.value) : null;

  // null = o usuário ainda não digitou: vale a sugestão calculada do rebanho
  const [gmdEditado, setGmdEditado] = useState<string | null>(null);
  const [custoDiaEditado, setCustoDiaEditado] = useState<string | null>(null);
  const [diasTxt, setDiasTxt] = useState('30');

  const podeVer = can('financeiro', 'read');
  const { data: custeio, isError } = useQuery({
    queryKey: [
      'mercado_ponto_equilibrio',
      activeTenantId,
      activeFarmId,
      isGlobalMode,
      rendimentoCarcacaPct,
    ],
    enabled: podeVer && !!activeTenantId && (isGlobalMode || !!activeFarmId),
    staleTime: 10 * 60 * 1000,
    retry: 1,
    queryFn: async (): Promise<Custeio> => {
      const { data, error } = await supabase.rpc('get_dashboard_custeio', {
        p_tenant_id: activeTenantId,
        p_fazenda_id: isGlobalMode ? null : activeFarmId,
        p_rendimento_pct: rendimentoCarcacaPct,
        p_preco_arroba: precoArroba,
      });
      if (error) {
        throw error;
      }
      return data as Custeio;
    },
  });

  const filtroFazenda = isGlobalMode ? null : activeFarmId;

  // GMD do rebanho: pesagens dos últimos 30 dias (mesma função do dashboard de Bovinocultura)
  const { data: gmdSugerido } = useQuery({
    queryKey: ['mercado_gmd_rebanho', activeTenantId, filtroFazenda],
    enabled: podeVer && !!activeTenantId && (isGlobalMode || !!activeFarmId),
    staleTime: 10 * 60 * 1000,
    queryFn: async (): Promise<number | null> => {
      const { data, error } = await supabase.rpc('calculate_herd_gmd', {
        p_tenant_id: activeTenantId,
        p_fazenda_id: filtroFazenda,
      });
      if (error) {
        throw error;
      }
      const v = Number(data);
      return Number.isFinite(v) && v > 0 ? v : null;
    },
  });

  // Custo diário por cabeça: consumo de nutrição registrado nos últimos 30 dias ÷ animais ÷ 30
  const { data: consumo30d } = useQuery({
    queryKey: ['mercado_consumo_30d', activeTenantId, filtroFazenda],
    enabled: podeVer && !!activeTenantId && (isGlobalMode || !!activeFarmId),
    staleTime: 10 * 60 * 1000,
    queryFn: async (): Promise<number> => {
      const d = new Date();
      d.setDate(d.getDate() - 30);
      const desde = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
      let q = supabase
        .from('custos_animal')
        .select('valor_total_aplicado')
        .eq('tenant_id', activeTenantId as string)
        .gte('data_consumo', desde)
        .limit(20000);
      if (filtroFazenda) {
        q = q.eq('fazenda_id', filtroFazenda);
      }
      const { data, error } = await q;
      if (error) {
        throw error;
      }
      return (data ?? []).reduce((acc, r: any) => acc + Number(r.valor_total_aplicado || 0), 0);
    },
  });

  const base = useMemo(
    () =>
      custeio && !custeio.sem_permissao
        ? {
            custoTotal: Number(custeio.custo_total) + Number(custeio.custo_perdas ?? 0),
            arrobasCarcaca: Number(custeio.arrobas_carcaca),
            animais: Number(custeio.animais_na_base),
          }
        : null,
    [custeio]
  );

  const hoje = base && precoArroba ? equilibrioHoje(base, precoArroba) : null;

  const animaisTotal = custeio?.animais_total ?? 0;
  const custoDiaSugerido =
    consumo30d && consumo30d > 0 && animaisTotal > 0 ? consumo30d / animaisTotal / 30 : null;
  const fmtCampo = (n: number | null | undefined, casas: number) =>
    n === null || n === undefined ? '' : n.toFixed(casas).replace('.', ',');

  const gmdTxt = gmdEditado ?? fmtCampo(gmdSugerido, 2);
  const custoDiaTxt = custoDiaEditado ?? fmtCampo(custoDiaSugerido, 2);

  const gmd = lerNumeroBR(gmdTxt);
  const custoDia = lerNumeroBR(custoDiaTxt);
  const dias = lerNumeroBR(diasTxt);
  const entradaOk =
    Number.isFinite(gmd) &&
    gmd > 0 &&
    gmd < 3 &&
    Number.isFinite(custoDia) &&
    custoDia >= 0 &&
    Number.isFinite(dias) &&
    dias > 0 &&
    dias <= 365;

  const segurar =
    base && precoArroba && entradaOk
      ? simularSegurar(base, {
          precoArroba,
          gmdKg: gmd,
          custoDiaCabeca: custoDia,
          rendimentoPct: rendimentoCarcacaPct,
          dias,
        })
      : null;

  if (!podeVer || isError || custeio?.sem_permissao || !hoje || !custeio) {
    return null;
  }

  return (
    <section className="intelligence-panel premium-card rtp">
      <div className="rtp-head">
        <div className="title-info">
          <Scale size={20} className="text-brand" />
          <div>
            <h3>Ponto de equilíbrio</h3>
            <p>
              Custo registrado do rebanho (compra, nutrição e sanidade) contra a @ do dia ·{' '}
              {custeio.animais_na_base} de {custeio.animais_total} animais com custo
              {Number(custeio.animais_perdas ?? 0) > 0 &&
                ` · inclui ${formatarCotacao(Number(custeio.custo_perdas ?? 0))} de perdas (${custeio.animais_perdas} ${Number(custeio.animais_perdas) === 1 ? 'cabeça' : 'cabeças'})`}
            </p>
          </div>
        </div>
      </div>

      <div className="rtp-grid">
        <div className="rtp-card">
          <div className="rtp-nome">Custo por @ produzida</div>
          <div className="rtp-valor">{formatarCotacao(hoje.custoArroba)}</div>
          <div className="rtp-linha">
            @ a {formatarCotacao(precoArroba)} (CEPEA{sufixoCotacaoVelha(boi?.date)}) · rend.{' '}
            {rendimentoCarcacaPct}%
          </div>
          <div
            className="rtp-leitura"
            style={{ color: hoje.margemArroba >= 0 ? '#059669' : '#dc2626' }}
          >
            {hoje.margemArroba >= 0 ? 'Margem de ' : 'Prejuízo de '}
            {formatarCotacao(Math.abs(hoje.margemArroba))} por @
          </div>
          <div className="rtp-fonte">
            Animal médio: {num(hoje.arrobasCabeca)} @ de carcaça · custo{' '}
            {formatarCotacao(hoje.custoCabeca)} · resultado {sinal(hoje.margemCabecaHoje)}
          </div>
        </div>

        <div className="rtp-card">
          <div className="rtp-nome">Vender agora ou segurar?</div>
          <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', margin: '8px 0 12px' }}>
            <Mini rotulo="GMD (kg/dia)" valor={gmdTxt} onChange={setGmdEditado} ph="0,9" />
            <Mini
              rotulo="Custo/dia (R$)"
              valor={custoDiaTxt}
              onChange={setCustoDiaEditado}
              ph="12,00"
            />
            <Mini rotulo="Dias" valor={diasTxt} onChange={setDiasTxt} ph="30" />
          </div>
          {segurar ? (
            <>
              <div
                className="rtp-leitura"
                style={{ color: segurar.ganhoDia >= 0 ? '#059669' : '#dc2626', marginTop: 0 }}
              >
                Cada dia a mais {segurar.ganhoDia >= 0 ? 'rende' : 'custa'}{' '}
                {formatarCotacao(Math.abs(segurar.ganhoDia))} por cabeça
              </div>
              <div className="rtp-linha">
                Em {num(dias, 0)} dias: {num(segurar.arrobasFinal)} @ · resultado{' '}
                <strong>{sinal(segurar.margemFinalCabeca)}</strong> (
                {sinal(segurar.diferencaVsHoje)} contra vender hoje)
              </div>
              {segurar.precoMinimoParaSegurar !== null && (
                <div className="rtp-fonte">
                  Só compensa segurar com a @ acima de{' '}
                  {formatarCotacao(segurar.precoMinimoParaSegurar)}. Preço da @ mantido constante;
                  sem frete nem quebra no embarque.
                </div>
              )}
            </>
          ) : (
            <div className="rtp-fonte">
              Informe o ganho de peso (GMD) e o custo diário por cabeça para comparar.
            </div>
          )}
          {(gmdEditado === null && gmdSugerido !== null) ||
          (custoDiaEditado === null && custoDiaSugerido !== null) ? (
            <div className="rtp-fonte" style={{ marginTop: 8 }}>
              {gmdEditado === null &&
                gmdSugerido !== null &&
                'GMD das pesagens dos últimos 30 dias'}
              {gmdEditado === null &&
                gmdSugerido !== null &&
                custoDiaEditado === null &&
                custoDiaSugerido !== null &&
                ' · '}
              {custoDiaEditado === null &&
                custoDiaSugerido !== null &&
                'custo/dia = nutrição registrada em 30 dias ÷ animais (sem sanidade, mão de obra e estrutura)'}
              . Edite para ajustar.
            </div>
          ) : null}
        </div>
      </div>
    </section>
  );
};

const Mini: React.FC<{
  rotulo: string;
  valor: string;
  onChange: (v: string) => void;
  ph: string;
}> = ({ rotulo, valor, onChange, ph }) => (
  <label style={{ fontSize: '0.74rem', fontWeight: 600, color: 'hsl(var(--text-muted))' }}>
    {rotulo}
    <input
      inputMode="decimal"
      placeholder={ph}
      value={valor}
      onChange={(e) => onChange(e.target.value)}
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
