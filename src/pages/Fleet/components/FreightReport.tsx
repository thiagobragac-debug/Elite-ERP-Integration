import React, { useMemo, useState } from 'react';
import { ArrowLeft, Download } from 'lucide-react';
import { exportToCSV } from '../../../utils/export';
import { formatDateBR, getTodayStr } from '../../../utils/date';
import { TIPOS_FRETE, type Frete } from '../hooks/useFreights';

const brl = (n: number) => n.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
const num = (n: number) => n.toLocaleString('pt-BR', { maximumFractionDigits: 1 });

interface Linha {
  chave: string;
  qtd: number;
  cabecas: number;
  uso: number;
  custo: number;
  receita: number;
}

/** Agrupa os fretes por uma chave e soma quantidade, cabeças, uso do caminhão, custo e receita. */
const agrupar = (lista: Frete[], chaveDe: (f: Frete) => string): Linha[] => {
  const mapa = new Map<string, Linha>();
  for (const f of lista) {
    const k = chaveDe(f);
    const l = mapa.get(k) || { chave: k, qtd: 0, cabecas: 0, uso: 0, custo: 0, receita: 0 };
    l.qtd += 1;
    l.cabecas += Number(f.cabecas || 0);
    l.uso += Number(f.uso || 0);
    l.custo += Number(f.custo_total || 0);
    l.receita += Number(f.valor_cobrado || 0);
    mapa.set(k, l);
  }
  return Array.from(mapa.values()).sort((a, b) => b.custo - a.custo);
};

const Tabela: React.FC<{
  titulo: string;
  coluna: string;
  linhas: Linha[];
  mostraUso?: boolean;
}> = ({ titulo, coluna, linhas, mostraUso }) => (
  <div style={{ marginBottom: '20px' }}>
    <h4 style={{ margin: '0 0 8px', fontSize: '14px' }}>{titulo}</h4>
    {linhas.length === 0 ? (
      <div className="sub-meta">Sem dados no período.</div>
    ) : (
      <div
        style={{ overflowX: 'auto', border: '1px solid hsl(var(--border))', borderRadius: '12px' }}
      >
        <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: '13px' }}>
          <thead>
            <tr style={{ textAlign: 'left', background: 'hsl(var(--border) / 0.25)' }}>
              <th style={{ padding: '8px 12px' }}>{coluna}</th>
              <th style={{ padding: '8px 12px', textAlign: 'right' }}>Fretes</th>
              <th style={{ padding: '8px 12px', textAlign: 'right' }}>Cabeças</th>
              {mostraUso && <th style={{ padding: '8px 12px', textAlign: 'right' }}>Uso (km/h)</th>}
              <th style={{ padding: '8px 12px', textAlign: 'right' }}>Custo</th>
              {mostraUso && (
                <th style={{ padding: '8px 12px', textAlign: 'right' }}>Custo por km/h</th>
              )}
              <th style={{ padding: '8px 12px', textAlign: 'right' }}>Custo por cabeça</th>
            </tr>
          </thead>
          <tbody>
            {linhas.map((l) => (
              <tr key={l.chave} style={{ borderTop: '1px solid hsl(var(--border) / 0.5)' }}>
                <td style={{ padding: '8px 12px', fontWeight: 600 }}>{l.chave}</td>
                <td style={{ padding: '8px 12px', textAlign: 'right' }}>{l.qtd}</td>
                <td style={{ padding: '8px 12px', textAlign: 'right' }}>{num(l.cabecas)}</td>
                {mostraUso && (
                  <td style={{ padding: '8px 12px', textAlign: 'right' }}>{num(l.uso)}</td>
                )}
                <td style={{ padding: '8px 12px', textAlign: 'right' }}>{brl(l.custo)}</td>
                {mostraUso && (
                  <td style={{ padding: '8px 12px', textAlign: 'right' }}>
                    {l.uso > 0 ? brl(l.custo / l.uso) : '—'}
                  </td>
                )}
                <td style={{ padding: '8px 12px', textAlign: 'right' }}>
                  {l.cabecas > 0 ? brl(l.custo / l.cabecas) : '—'}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    )}
  </div>
);

/** Relatório de logística: custo dos fretes por tipo, transportadora, caminhão e destino, em um período. */
export const FreightReport: React.FC<{ fretes: Frete[]; onVoltar: () => void }> = ({
  fretes,
  onVoltar,
}) => {
  const hoje = getTodayStr();
  const [de, setDe] = useState(`${hoje.slice(0, 4)}-01-01`);
  const [ate, setAte] = useState(hoje);

  const filtrados = useMemo(
    () => fretes.filter((f) => String(f.data) >= de && String(f.data) <= ate),
    [fretes, de, ate]
  );

  const tot = useMemo(() => {
    const prest = filtrados.filter((f) => f.tipo === 'PRESTACAO');
    return {
      qtd: filtrados.length,
      cabecas: filtrados.reduce((a, f) => a + Number(f.cabecas || 0), 0),
      custo: filtrados.reduce((a, f) => a + Number(f.custo_total || 0), 0),
      receita: prest.reduce((a, f) => a + Number(f.valor_cobrado || 0), 0),
      margem: prest.reduce((a, f) => a + Number(f.margem || 0), 0),
    };
  }, [filtrados]);

  const porTipo = useMemo(() => agrupar(filtrados, (f) => TIPOS_FRETE[f.tipo].rotulo), [filtrados]);
  const porTransp = useMemo(
    () =>
      agrupar(
        filtrados.filter((f) => f.transportadora_nome),
        (f) => f.transportadora_nome as string
      ),
    [filtrados]
  );
  const porCaminhao = useMemo(
    () =>
      agrupar(
        filtrados.filter((f) => f.maquina_nome),
        (f) => f.maquina_nome as string
      ),
    [filtrados]
  );
  const porDestino = useMemo(
    () => agrupar(filtrados, (f) => f.destino || 'Sem destino').slice(0, 15),
    [filtrados]
  );

  const exportar = () =>
    exportToCSV(
      filtrados.map((f) => ({
        Data: formatDateBR(f.data),
        Tipo: TIPOS_FRETE[f.tipo].rotulo,
        Origem: f.origem || '',
        Destino: f.destino || '',
        Lote: f.lote_nome || '',
        Cabecas: f.cabecas ?? '',
        Caminhao: f.maquina_nome || '',
        Uso: f.uso ?? '',
        Operador: f.operador || '',
        Transportadora: f.transportadora_nome || '',
        'Custo terceiro': f.valor_terceiro,
        'Custo proprio': f.custo_proprio,
        'Custo total': f.custo_total,
        Cliente: f.cliente_nome || '',
        Cobrado: f.valor_cobrado,
        Margem: f.margem ?? '',
      })),
      `relatorio-fretes-${de}-a-${ate}`
    );

  const cartao = (rotulo: string, valor: string) => (
    <div
      style={{
        flex: '1 1 140px',
        padding: '12px 14px',
        border: '1px solid hsl(var(--border))',
        borderRadius: '12px',
      }}
    >
      <div className="sub-meta" style={{ fontSize: '11px' }}>
        {rotulo}
      </div>
      <div style={{ fontWeight: 800, fontSize: '18px' }}>{valor}</div>
    </div>
  );

  return (
    <div className="freight-report">
      <div
        style={{
          display: 'flex',
          flexWrap: 'wrap',
          alignItems: 'flex-end',
          gap: '12px',
          marginBottom: '16px',
        }}
      >
        <button type="button" className="secondary-btn" onClick={onVoltar}>
          <ArrowLeft size={16} /> Voltar aos fretes
        </button>
        <div className="tauze-field-group" style={{ margin: 0 }}>
          <label className="tauze-label">De</label>
          <input
            className="tauze-input"
            type="date"
            value={de}
            max={ate}
            onChange={(e) => setDe(e.target.value)}
          />
        </div>
        <div className="tauze-field-group" style={{ margin: 0 }}>
          <label className="tauze-label">Até</label>
          <input
            className="tauze-input"
            type="date"
            value={ate}
            min={de}
            onChange={(e) => setAte(e.target.value)}
          />
        </div>
        <button
          type="button"
          className="secondary-btn"
          style={{ marginLeft: 'auto' }}
          disabled={filtrados.length === 0}
          onClick={exportar}
        >
          <Download size={16} /> Exportar CSV
        </button>
      </div>

      <div style={{ display: 'flex', flexWrap: 'wrap', gap: '10px', marginBottom: '20px' }}>
        {cartao('Fretes', String(tot.qtd))}
        {cartao('Cabeças movimentadas', num(tot.cabecas))}
        {cartao('Custo total', brl(tot.custo))}
        {cartao('Custo por cabeça', tot.cabecas > 0 ? brl(tot.custo / tot.cabecas) : '—')}
        {tot.receita > 0 && cartao('Cobrado de terceiros', brl(tot.receita))}
        {tot.receita > 0 && cartao('Margem do serviço', brl(tot.margem))}
      </div>

      <Tabela titulo="Por tipo de frete" coluna="Tipo" linhas={porTipo} />
      <Tabela titulo="Por transportadora" coluna="Transportadora" linhas={porTransp} />
      <Tabela titulo="Por caminhão próprio" coluna="Caminhão" linhas={porCaminhao} mostraUso />
      <Tabela titulo="Principais destinos" coluna="Destino" linhas={porDestino} />
      {fretes.length >= 500 && (
        <div className="sub-meta">Mostrando os 500 fretes mais recentes.</div>
      )}
    </div>
  );
};
