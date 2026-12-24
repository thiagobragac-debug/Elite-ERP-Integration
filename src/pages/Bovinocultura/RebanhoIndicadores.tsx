import { concordar, quantos } from '../../lib/concordar';
import React, { useMemo, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { Download, FileText } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { getTodayStr } from '../../utils/date';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { rotuloEra, type EraAnimal } from '../../utils/animalUtils';

interface LinhaEstoque {
  sexo: string;
  era: EraAnimal;
  cabecas: number;
}

interface LinhaCategoria {
  sexo: string;
  era: EraAnimal;
  mortes: number;
  base: number;
  taxa_pct: number | null;
}

interface Indicadores {
  dias: number;
  rendimento_carcaca_pct: number;
  area_pastos_ha: number;
  sem_data_saida: number;
  estoque: { linhas: LinhaEstoque[]; total: number };
  mortalidade: {
    mortes: number;
    base: number;
    taxa_pct: number | null;
    por_categoria: LinhaCategoria[];
    por_causa: { causa: string; cabecas: number }[];
  };
  desfrute: {
    vendas: number;
    abates: number;
    rebanho_medio: number;
    taxa_pct: number | null;
  };
  lotacao: {
    ua_media: number | null;
    ua_confinada_media?: number | null;
    area_ha: number;
    ua_por_ha: number | null;
  };
  arrobas: {
    ganho_kg: number;
    total: number;
    por_ha: number | null;
    por_ha_ano: number | null;
    perdidas_morte?: number | null;
    perdidas_outras?: number | null;
  };
  saidas_comerciais: {
    cabecas: number;
    cabecas_com_idade: number;
    idade_media_meses: number | null;
    peso_medio_kg: number | null;
  };
}

const primeiroDiaDoAno = () => `${getTodayStr().slice(0, 4)}-01-01`;
const rotuloSexo = (s: string) => (s === 'M' ? 'Machos' : s === 'F' ? 'Fêmeas' : 'Não informado');
const SEM_DADOS = 'Sem dados';

const num = (v: number | null | undefined, casas = 1): string =>
  v === null || v === undefined || !Number.isFinite(Number(v))
    ? SEM_DADOS
    : Number(v).toLocaleString('pt-BR', {
        minimumFractionDigits: casas,
        maximumFractionDigits: casas,
      });
const pct = (v: number | null | undefined) =>
  v === null || v === undefined ? SEM_DADOS : `${num(v, 2)}%`;

const dataBR = (iso: string) => iso.split('-').reverse().join('/');

/**
 * Indicadores do rebanho (REB-42): estoque por era e sexo, mortalidade, desfrute, lotação média,
 * arrobas produzidas por hectare e idade/peso de quem saiu por venda ou abate.
 */
export const RebanhoIndicadores: React.FC = () => {
  const { activeFarmId, activeTenantId } = useFarmFilter();
  const [ini, setIni] = useState(primeiroDiaDoAno());
  const [fim, setFim] = useState(getTodayStr());

  const periodoOk = !!ini && !!fim && ini <= fim;
  const { data, isLoading, error } = useQuery({
    queryKey: ['rebanho_indicadores', activeTenantId, activeFarmId, ini, fim],
    enabled: !!activeTenantId && periodoOk,
    queryFn: async () => {
      const { data: r, error: e } = await supabase.rpc('rebanho_indicadores', {
        p_fazenda_id: (activeFarmId || null) as any,
        p_ini: ini,
        p_fim: fim,
      });
      if (e) {
        throw e;
      }
      return r as unknown as Indicadores;
    },
  });

  const linhasDeclaracao = useMemo(
    () =>
      (data?.estoque.linhas ?? []).map((l) => ({
        Sexo: rotuloSexo(l.sexo),
        Idade: rotuloEra(l.era),
        Cabeças: l.cabecas,
      })),
    [data]
  );

  const linhasExport = useMemo(() => {
    if (!data) {
      return [];
    }
    const i = (grupo: string, indicador: string, valor: string, detalhe = '') => ({
      Grupo: grupo,
      Indicador: indicador,
      Valor: valor,
      Detalhe: detalhe,
    });
    return [
      ...data.estoque.linhas.map((l) =>
        i('Estoque', `${rotuloSexo(l.sexo)} · ${rotuloEra(l.era)}`, String(l.cabecas), 'cabeças')
      ),
      i('Estoque', 'Total', String(data.estoque.total), 'cabeças'),
      i(
        'Mortalidade',
        'Taxa no período',
        pct(data.mortalidade.taxa_pct),
        `${quantos(data.mortalidade.mortes, 'morte', 'mortes')} em ${quantos(data.mortalidade.base, 'cabeça', 'cabeças')}`
      ),
      ...data.mortalidade.por_categoria.map((c) =>
        i(
          'Mortalidade por categoria',
          `${rotuloSexo(c.sexo)} · ${rotuloEra(c.era)}`,
          pct(c.taxa_pct),
          `${c.mortes} mortes sobre ${c.base}`
        )
      ),
      ...data.mortalidade.por_causa.map((c) =>
        i('Mortalidade por causa', c.causa, String(c.cabecas), 'cabeças')
      ),
      i(
        'Desfrute',
        'Taxa no período',
        pct(data.desfrute.taxa_pct),
        `${data.desfrute.vendas} vendas + ${data.desfrute.abates} abates sobre rebanho médio de ${num(data.desfrute.rebanho_medio, 1)}`
      ),
      i('Lotação', 'UA média', num(data.lotacao.ua_media, 2), 'UA = 450 kg de peso vivo'),
      i(
        'Lotação',
        'UA por hectare',
        num(data.lotacao.ua_por_ha, 2),
        `${num(data.lotacao.area_ha, 1)} ha de pasto`
      ),
      i(
        'Arrobas produzidas',
        'Total',
        num(data.arrobas.total, 1),
        `rendimento de carcaça ${data.rendimento_carcaca_pct}%`
      ),
      i('Arrobas perdidas', 'Por morte', num(data.arrobas.perdidas_morte ?? 0, 1)),
      i('Arrobas perdidas', 'Por roubo e doação', num(data.arrobas.perdidas_outras ?? 0, 1)),
      i('Arrobas produzidas', 'Por hectare', num(data.arrobas.por_ha, 2)),
      i('Arrobas produzidas', 'Por hectare por ano', num(data.arrobas.por_ha_ano, 2)),
      i(
        'Vendas e abates',
        'Idade média (meses)',
        num(data.saidas_comerciais.idade_media_meses, 1),
        quantos(data.saidas_comerciais.cabecas, 'cabeça', 'cabeças')
      ),
      i('Vendas e abates', 'Peso médio (kg)', num(data.saidas_comerciais.peso_medio_kg, 1)),
    ];
  }, [data]);

  const nome = `indicadores_rebanho_${ini}_${fim}`;
  const semDados = linhasExport.length === 0;

  const cartao = (titulo: string, valor: string, apoio: string) => (
    <div
      key={titulo}
      className="glass-card"
      style={{ padding: '16px', minWidth: '220px', flex: '1 1 220px' }}
    >
      <div style={{ fontSize: '12px', opacity: 0.7, fontWeight: 600 }}>{titulo}</div>
      <div style={{ fontSize: '26px', fontWeight: 800, margin: '4px 0' }}>{valor}</div>
      <div style={{ fontSize: '12px', opacity: 0.7 }}>{apoio}</div>
    </div>
  );

  return (
    <div className="animate-slide-up" style={{ padding: '24px' }}>
      <header className="page-header" style={{ marginBottom: '16px' }}>
        <h1 className="page-title">Indicadores do rebanho</h1>
        <p className="page-subtitle">
          Estoque por idade e sexo, mortalidade, desfrute, lotação e arrobas produzidas por hectare.
        </p>
      </header>

      <div style={{ display: 'flex', gap: '12px', flexWrap: 'wrap', marginBottom: '16px' }}>
        <div className="tauze-field-group">
          <label className="tauze-label" htmlFor="ind-ini">
            De
          </label>
          <input
            id="ind-ini"
            type="date"
            className="tauze-input"
            value={ini}
            max={fim || undefined}
            onChange={(e) => setIni(e.target.value)}
          />
        </div>
        <div className="tauze-field-group">
          <label className="tauze-label" htmlFor="ind-fim">
            Até
          </label>
          <input
            id="ind-fim"
            type="date"
            className="tauze-input"
            value={fim}
            min={ini || undefined}
            max={getTodayStr()}
            onChange={(e) => setFim(e.target.value)}
          />
        </div>
        <div style={{ display: 'flex', gap: '8px', alignItems: 'flex-end', flexWrap: 'wrap' }}>
          <button
            className="glass-btn secondary"
            disabled={semDados}
            onClick={() => exportToCSV(linhasExport, nome)}
          >
            <Download size={16} /> CSV
          </button>
          <button
            className="glass-btn secondary"
            disabled={semDados}
            onClick={() => void exportToExcel(linhasExport, nome)}
          >
            <Download size={16} /> Excel
          </button>
          <button
            className="glass-btn secondary"
            disabled={semDados}
            onClick={() => void exportToPDF(linhasExport, nome, 'Indicadores do rebanho')}
          >
            <Download size={16} /> PDF
          </button>
          <button
            className="glass-btn"
            disabled={linhasDeclaracao.length === 0}
            onClick={() =>
              void exportToPDF(
                [
                  ...linhasDeclaracao,
                  { Sexo: 'TOTAL', Idade: '', Cabeças: data?.estoque.total ?? 0 },
                ],
                `declaracao_rebanho_${fim}`,
                `Declaração de rebanho em ${dataBR(fim)}`
              )
            }
          >
            <FileText size={16} /> Declaração de rebanho
          </button>
        </div>
      </div>

      {!periodoOk && (
        <div role="alert" style={{ color: '#ef4444', fontSize: '13px' }}>
          A data inicial não pode ser maior que a final.
        </div>
      )}
      {error && (
        <div role="alert" style={{ color: '#ef4444', fontSize: '13px' }}>
          {(error as Error).message || 'Não foi possível calcular os indicadores.'}
        </div>
      )}
      {isLoading && <div>Calculando…</div>}

      {data && (
        <>
          {data.sem_data_saida > 0 && (
            <div
              role="alert"
              style={{ color: '#b45309', fontSize: '13px', marginBottom: '12px', fontWeight: 600 }}
            >
              {concordar(
                `${data.sem_data_saida} animal(is) fora do rebanho estão sem data de saída: os números do período podem ficar incompletos até isso ser corrigido.`
              )}
            </div>
          )}

          <div style={{ display: 'flex', gap: '12px', flexWrap: 'wrap', marginBottom: '20px' }}>
            {cartao(
              'Mortalidade',
              pct(data.mortalidade.taxa_pct),
              `${data.mortalidade.mortes} mortes sobre ${quantos(data.mortalidade.base, 'cabeça', 'cabeças')}`
            )}
            {cartao(
              'Desfrute',
              pct(data.desfrute.taxa_pct),
              `${data.desfrute.vendas} vendas + ${data.desfrute.abates} abates sobre rebanho médio de ${num(data.desfrute.rebanho_medio, 1)}`
            )}
            {cartao(
              'Lotação média',
              data.lotacao.ua_por_ha === null
                ? SEM_DADOS
                : `${num(data.lotacao.ua_por_ha, 2)} UA/ha`,
              `${num(data.lotacao.ua_media, 1)} UA em ${num(data.lotacao.area_ha, 1)} ha de pasto${
                Number(data.lotacao.ua_confinada_media) > 0
                  ? ` · ${num(data.lotacao.ua_confinada_media!, 1)} UA em confinamento ficam de fora`
                  : ''
              }`
            )}
            {cartao(
              'Arrobas produzidas',
              `${num(data.arrobas.total, 1)} @`,
              `Rendimento de carcaça ${data.rendimento_carcaca_pct}% · arroba de 15 kg`
            )}
            {cartao(
              'Arrobas perdidas',
              `${num(Number(data.arrobas.perdidas_morte ?? 0) + Number(data.arrobas.perdidas_outras ?? 0), 1)} @`,
              `${num(Number(data.arrobas.perdidas_morte ?? 0), 1)} @ por morte · ${num(Number(data.arrobas.perdidas_outras ?? 0), 1)} @ por roubo e doação (não entram na produção)`
            )}
            {cartao(
              'Arrobas por hectare por ano',
              data.arrobas.por_ha_ano === null
                ? SEM_DADOS
                : `${num(data.arrobas.por_ha_ano, 2)} @/ha/ano`,
              data.arrobas.por_ha === null
                ? 'Cadastre a área dos pastos'
                : `${num(data.arrobas.por_ha, 2)} @/ha no período de ${data.dias} dias`
            )}
            {cartao(
              'Idade e peso de venda e abate',
              data.saidas_comerciais.cabecas === 0
                ? SEM_DADOS
                : `${num(data.saidas_comerciais.idade_media_meses, 1)} meses`,
              data.saidas_comerciais.cabecas === 0
                ? 'Nenhuma venda ou abate no período'
                : `Peso médio ${num(data.saidas_comerciais.peso_medio_kg, 1)} kg · ${quantos(data.saidas_comerciais.cabecas, 'cabeça', 'cabeças')}`
            )}
          </div>

          <div style={{ display: 'flex', gap: '24px', flexWrap: 'wrap', alignItems: 'flex-start' }}>
            <section style={{ flex: '1 1 320px' }}>
              <h2 style={{ fontSize: '15px', fontWeight: 700, marginBottom: '8px' }}>
                Estoque em {dataBR(fim)}
              </h2>
              {data.estoque.linhas.length === 0 ? (
                <p style={{ fontSize: '13px', opacity: 0.7 }}>
                  Nenhum animal no rebanho nesta data.
                </p>
              ) : (
                <table className="data-table" style={{ width: '100%', fontSize: '13px' }}>
                  <thead>
                    <tr>
                      <th style={{ textAlign: 'left' }}>Sexo</th>
                      <th style={{ textAlign: 'left' }}>Idade</th>
                      <th style={{ textAlign: 'right' }}>Cabeças</th>
                    </tr>
                  </thead>
                  <tbody>
                    {data.estoque.linhas.map((l) => (
                      <tr key={`${l.sexo}-${l.era}`}>
                        <td>{rotuloSexo(l.sexo)}</td>
                        <td>{rotuloEra(l.era)}</td>
                        <td style={{ textAlign: 'right' }}>{l.cabecas}</td>
                      </tr>
                    ))}
                    <tr style={{ fontWeight: 800 }}>
                      <td colSpan={2}>Total</td>
                      <td style={{ textAlign: 'right' }}>{data.estoque.total}</td>
                    </tr>
                  </tbody>
                </table>
              )}
            </section>

            <section style={{ flex: '1 1 320px' }}>
              <h2 style={{ fontSize: '15px', fontWeight: 700, marginBottom: '8px' }}>
                Mortes por causa
              </h2>
              {data.mortalidade.por_causa.length === 0 ? (
                <p style={{ fontSize: '13px', opacity: 0.7 }}>
                  Nenhuma morte registrada no período.
                </p>
              ) : (
                <table className="data-table" style={{ width: '100%', fontSize: '13px' }}>
                  <thead>
                    <tr>
                      <th style={{ textAlign: 'left' }}>Causa</th>
                      <th style={{ textAlign: 'right' }}>Cabeças</th>
                    </tr>
                  </thead>
                  <tbody>
                    {data.mortalidade.por_causa.map((c) => (
                      <tr key={c.causa}>
                        <td>{c.causa}</td>
                        <td style={{ textAlign: 'right' }}>{c.cabecas}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              )}
            </section>
          </div>
        </>
      )}

      {!data && !isLoading && !error && periodoOk && (
        <p style={{ fontSize: '13px', opacity: 0.7 }}>Escolha o período para ver os indicadores.</p>
      )}
    </div>
  );
};

export default RebanhoIndicadores;
