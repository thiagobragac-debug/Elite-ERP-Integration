import React, { useEffect, useState } from 'react';
import { Hourglass } from 'lucide-react';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { formatDateBR } from '../../../utils/date';
import { exportToExcel } from '../../../utils/export';
import type { TipoTitulo } from '../titulos';

interface Linha {
  parceiro_id: string | null;
  parceiro: string;
  a_vencer: number;
  d1_30: number;
  d31_60: number;
  d61_90: number;
  d90_mais: number;
  total: number;
  titulos: number;
  mais_antigo: string;
}

const brl = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

/** Carteira por idade: o que está em aberto por cliente/fornecedor, separado por faixa de atraso. */
export const CarteiraIdadePanel: React.FC<{
  tipo: TipoTitulo;
  isOpen: boolean;
  onClose: () => void;
}> = ({ tipo, isOpen, onClose }) => {
  const { activeTenantId, activeFarmId } = useFarmFilter();
  const [linhas, setLinhas] = useState<Linha[] | null>(null);
  const pagar = tipo === 'payable';

  useEffect(() => {
    if (!isOpen || !activeTenantId) {
      return;
    }
    let ativo = true;
    queueMicrotask(() => setLinhas(null));
    supabase
      .rpc('financeiro_aging', {
        p_tipo: pagar ? 'PAGAR' : 'RECEBER',
        p_fazenda_id: activeFarmId || null,
      })
      .then(({ data }) => {
        if (ativo) {
          setLinhas(((data as Linha[]) || []).map((l) => ({ ...l })));
        }
      });
    return () => {
      ativo = false;
    };
  }, [isOpen, activeTenantId, activeFarmId, pagar]);

  const soma = (k: keyof Linha) => (linhas || []).reduce((s, l) => s + Number(l[k] || 0), 0);
  const vencido = soma('d1_30') + soma('d31_60') + soma('d61_90') + soma('d90_mais');
  const celula = (v: number, perigo = false) => (
    <td
      style={{
        padding: 6,
        textAlign: 'right',
        color: v > 0 && perigo ? '#e11d48' : undefined,
        fontWeight: perigo && v > 0 ? 700 : 400,
      }}
    >
      {v > 0 ? brl(Number(v)) : '—'}
    </td>
  );

  return (
    <SidePanel
      size="xlarge"
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={(e) => e?.preventDefault?.()}
      title={pagar ? 'Contas a pagar por idade' : 'Contas a receber por idade (inadimplência)'}
      subtitle="Só títulos em aberto, por faixa de dias de atraso"
      icon={Hourglass}
      hideSubmit={true}
      cancelLabel="FECHAR"
    >
      <section className="tauze-form-section">
        <div style={{ display: 'flex', gap: 24, marginBottom: 14, fontSize: 13, flexWrap: 'wrap' }}>
          <span>
            Em aberto: <b>{brl(soma('total'))}</b>
          </span>
          <span style={{ color: vencido > 0 ? '#e11d48' : undefined }}>
            Vencido: <b>{brl(vencido)}</b>
            {soma('total') > 0 ? ` (${Math.round((vencido / soma('total')) * 100)}%)` : ''}
          </span>
          {linhas && linhas.length > 0 && (
            <button
              type="button"
              className="glass-btn secondary"
              onClick={() =>
                exportToExcel(
                  linhas.map((l) => ({
                    [pagar ? 'Fornecedor' : 'Cliente']: l.parceiro,
                    A_vencer: l.a_vencer,
                    Atraso_1_a_30_dias: l.d1_30,
                    Atraso_31_a_60_dias: l.d31_60,
                    Atraso_61_a_90_dias: l.d61_90,
                    Atraso_mais_de_90_dias: l.d90_mais,
                    Total_em_aberto: l.total,
                    Titulos: l.titulos,
                    Vencimento_mais_antigo: formatDateBR(l.mais_antigo),
                  })),
                  pagar ? 'carteira_a_pagar_por_idade' : 'carteira_a_receber_por_idade'
                )
              }
            >
              EXPORTAR
            </button>
          )}
        </div>
        {linhas === null ? (
          <div style={{ fontSize: 13 }}>Carregando...</div>
        ) : linhas.length === 0 ? (
          <div style={{ fontSize: 13, color: 'hsl(var(--text-muted))' }}>
            Nenhum título em aberto.
          </div>
        ) : (
          <table style={{ width: '100%', fontSize: 12, borderCollapse: 'collapse' }}>
            <thead>
              <tr style={{ color: 'hsl(var(--text-muted))', textAlign: 'right' }}>
                <th style={{ textAlign: 'left', padding: 6 }}>
                  {pagar ? 'Fornecedor' : 'Cliente'}
                </th>
                <th style={{ padding: 6 }}>A vencer</th>
                <th style={{ padding: 6 }}>1–30 d</th>
                <th style={{ padding: 6 }}>31–60 d</th>
                <th style={{ padding: 6 }}>61–90 d</th>
                <th style={{ padding: 6 }}>&gt; 90 d</th>
                <th style={{ padding: 6 }}>Total</th>
                <th style={{ padding: 6 }}>Mais antigo</th>
              </tr>
            </thead>
            <tbody>
              {linhas.map((l) => (
                <tr
                  key={l.parceiro_id || 'sem'}
                  style={{ borderTop: '1px solid hsl(var(--border))' }}
                >
                  <td style={{ padding: 6, fontWeight: 700 }}>
                    {l.parceiro}{' '}
                    <span style={{ color: 'hsl(var(--text-muted))', fontWeight: 400 }}>
                      ({l.titulos})
                    </span>
                  </td>
                  {celula(Number(l.a_vencer))}
                  {celula(Number(l.d1_30), true)}
                  {celula(Number(l.d31_60), true)}
                  {celula(Number(l.d61_90), true)}
                  {celula(Number(l.d90_mais), true)}
                  <td style={{ padding: 6, textAlign: 'right', fontWeight: 800 }}>
                    {brl(Number(l.total))}
                  </td>
                  <td style={{ padding: 6, textAlign: 'right' }}>{formatDateBR(l.mais_antigo)}</td>
                </tr>
              ))}
              <tr
                style={{
                  borderTop: '2px solid hsl(var(--border))',
                  fontWeight: 800,
                  textAlign: 'right',
                }}
              >
                <td style={{ padding: 6, textAlign: 'left' }}>Total</td>
                <td style={{ padding: 6 }}>{brl(soma('a_vencer'))}</td>
                <td style={{ padding: 6 }}>{brl(soma('d1_30'))}</td>
                <td style={{ padding: 6 }}>{brl(soma('d31_60'))}</td>
                <td style={{ padding: 6 }}>{brl(soma('d61_90'))}</td>
                <td style={{ padding: 6 }}>{brl(soma('d90_mais'))}</td>
                <td style={{ padding: 6 }}>{brl(soma('total'))}</td>
                <td />
              </tr>
            </tbody>
          </table>
        )}
      </section>
    </SidePanel>
  );
};
