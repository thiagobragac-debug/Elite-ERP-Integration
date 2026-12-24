import React, { useCallback, useEffect, useMemo, useState } from 'react';
import toast from 'react-hot-toast';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { usePermissions } from '../../hooks/usePermissions';

interface Parametro {
  id: string;
  ano: number;
  regime_tributario: 'simples' | 'presumido' | 'real';
  pct_credito_presumido: number | null;
  observacao: string | null;
}

interface LinhaApuracao {
  nota_id: string;
  numero_nota: string;
  fornecedor: string | null;
  data_entrada: string;
  total_destacado: number;
  credito_destacado_apuravel: number | null;
  credito_presumido: number | null;
  produtor_rural_pf: boolean;
  situacao: string;
}

const REGIMES: Record<string, string> = {
  simples: 'Simples Nacional',
  presumido: 'Lucro Presumido',
  real: 'Lucro Real',
};

const brl = (v: number | null | undefined) =>
  v == null ? '—' : Number(v).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

interface Props {
  isOpen: boolean;
  onClose: () => void;
}

/**
 * Parâmetros da reforma tributária e apuração (a validar) do crédito nas compras.
 * Não há percentual embutido: o cliente/contador informa o regime e o percentual de crédito
 * presumido de cada ano. Os valores são estimativa para conferência, não escrituração.
 */
export const ReformaCreditoModal: React.FC<Props> = ({ isOpen, onClose }) => {
  const { activeTenantId } = useTenant();
  const { can } = usePermissions();
  const podeEscrever = can('compras', 'write');
  const podeExcluir = can('compras', 'delete');
  const [parametros, setParametros] = useState<Parametro[]>([]);
  const [linhas, setLinhas] = useState<LinhaApuracao[]>([]);
  const [loading, setLoading] = useState(false);
  const [ano, setAno] = useState(String(new Date().getFullYear()));
  const [regime, setRegime] = useState<'simples' | 'presumido' | 'real'>('presumido');
  const [pct, setPct] = useState('');
  const [obs, setObs] = useState('');

  const carregar = useCallback(async () => {
    if (!activeTenantId) {
      return;
    }
    setLoading(true);
    const [p, v] = await Promise.all([
      supabase
        .from('reforma_parametros')
        .select('id, ano, regime_tributario, pct_credito_presumido, observacao')
        .eq('tenant_id', activeTenantId)
        .order('ano', { ascending: false }),
      supabase
        .from('vw_creditos_fiscais_compras')
        .select(
          'nota_id, numero_nota, fornecedor, data_entrada, total_destacado, credito_destacado_apuravel, credito_presumido, produtor_rural_pf, situacao'
        )
        .eq('tenant_id', activeTenantId)
        .order('data_entrada', { ascending: false })
        .limit(200),
    ]);
    if (p.error) {
      toast.error(`Erro ao carregar parâmetros: ${p.error.message}`);
    }
    if (v.error) {
      toast.error(`Erro ao carregar a apuração: ${v.error.message}`);
    }
    setParametros((p.data as Parametro[]) || []);
    setLinhas((v.data as LinhaApuracao[]) || []);
    setLoading(false);
  }, [activeTenantId]);

  useEffect(() => {
    if (isOpen) {
      queueMicrotask(() => carregar());
    }
  }, [isOpen, carregar]);

  const totais = useMemo(
    () => ({
      destacado: linhas.reduce((a, l) => a + Number(l.total_destacado || 0), 0),
      apuravel: linhas.reduce((a, l) => a + Number(l.credito_destacado_apuravel || 0), 0),
      presumido: linhas.reduce((a, l) => a + Number(l.credito_presumido || 0), 0),
    }),
    [linhas]
  );

  if (!isOpen) {
    return null;
  }

  const salvar = async () => {
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para alterar os parâmetros.');
      return;
    }
    const anoNum = parseInt(ano, 10);
    if (!(anoNum >= 2026 && anoNum <= 2040)) {
      toast.error('Informe um ano entre 2026 e 2040.');
      return;
    }
    const pctNum = pct.trim() === '' ? null : parseFloat(pct.replace(',', '.'));
    if (pctNum !== null && (Number.isNaN(pctNum) || pctNum < 0 || pctNum > 100)) {
      toast.error('O percentual de crédito presumido deve estar entre 0 e 100.');
      return;
    }
    const { error } = await supabase.from('reforma_parametros').upsert(
      {
        tenant_id: activeTenantId,
        ano: anoNum,
        regime_tributario: regime,
        pct_credito_presumido: pctNum,
        observacao: obs.trim() || null,
        updated_at: new Date().toISOString(),
      },
      { onConflict: 'tenant_id,ano' }
    );
    if (error) {
      toast.error(`Não foi possível salvar: ${error.message}`);
      return;
    }
    toast.success('Parâmetro salvo.');
    setPct('');
    setObs('');
    carregar();
  };

  const remover = async (id: string) => {
    if (!podeExcluir) {
      toast.error('Seu perfil não tem permissão para remover parâmetros.');
      return;
    }
    const { error } = await supabase.from('reforma_parametros').delete().eq('id', id);
    if (error) {
      toast.error(`Não foi possível remover: ${error.message}`);
      return;
    }
    toast.success('Parâmetro removido.');
    carregar();
  };

  const celula: React.CSSProperties = { padding: '6px 8px', fontSize: 12, textAlign: 'left' };

  return (
    <div
      role="dialog"
      aria-modal="true"
      style={{
        position: 'fixed',
        inset: 0,
        background: 'rgba(0,0,0,0.45)',
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        zIndex: 1000,
      }}
    >
      <div
        style={{
          background: 'hsl(var(--bg-card, 0 0% 100%))',
          color: 'inherit',
          borderRadius: 12,
          padding: 24,
          width: 'min(900px, 94vw)',
          maxHeight: '90vh',
          overflowY: 'auto',
          boxShadow: '0 20px 50px rgba(0,0,0,0.3)',
        }}
      >
        <h3 style={{ margin: '0 0 4px', fontSize: 17 }}>
          Reforma tributária — crédito nas compras
        </h3>
        <p style={{ margin: '0 0 14px', fontSize: 12, opacity: 0.75 }}>
          Estimativa para conferência, sem valor fiscal. O sistema não traz percentuais prontos:
          informe os do seu contador. Sem parâmetro para o ano, a apuração fica em branco. O crédito
          presumido usa o valor total da nota de produtor rural pessoa física como base.
        </p>

        <h4 style={{ margin: '0 0 8px', fontSize: 13 }}>Parâmetros por ano</h4>
        {podeEscrever && (
          <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', alignItems: 'flex-end' }}>
            <label style={{ fontSize: 11 }}>
              Ano
              <input
                className="tauze-input"
                type="number"
                min={2026}
                max={2040}
                value={ano}
                onChange={(e) => setAno(e.target.value)}
                style={{ width: 90, display: 'block' }}
              />
            </label>
            <label style={{ fontSize: 11 }}>
              Regime
              <select
                className="tauze-input"
                value={regime}
                onChange={(e) => setRegime(e.target.value as 'simples' | 'presumido' | 'real')}
                style={{ display: 'block' }}
              >
                {Object.entries(REGIMES).map(([k, v]) => (
                  <option key={k} value={k}>
                    {v}
                  </option>
                ))}
              </select>
            </label>
            <label style={{ fontSize: 11 }}>
              % crédito presumido (produtor PF)
              <input
                className="tauze-input"
                type="text"
                inputMode="decimal"
                placeholder="vazio = não calcular"
                value={pct}
                onChange={(e) => setPct(e.target.value)}
                style={{ width: 170, display: 'block' }}
              />
            </label>
            <label style={{ fontSize: 11, flex: 1, minWidth: 160 }}>
              Observação
              <input
                className="tauze-input"
                type="text"
                placeholder="Ex: conforme ato do ano"
                value={obs}
                onChange={(e) => setObs(e.target.value)}
                style={{ width: '100%', display: 'block' }}
              />
            </label>
            <button type="button" className="primary-btn" onClick={salvar}>
              Salvar parâmetro
            </button>
          </div>
        )}

        <table style={{ width: '100%', marginTop: 10, borderCollapse: 'collapse' }}>
          <thead>
            <tr style={{ borderBottom: '1px solid #e2e8f0' }}>
              <th style={celula}>Ano</th>
              <th style={celula}>Regime</th>
              <th style={celula}>% presumido</th>
              <th style={celula}>Observação</th>
              <th style={celula} />
            </tr>
          </thead>
          <tbody>
            {parametros.length === 0 && (
              <tr>
                <td style={celula} colSpan={5}>
                  Nenhum parâmetro cadastrado.
                </td>
              </tr>
            )}
            {parametros.map((p) => (
              <tr key={p.id} style={{ borderBottom: '1px solid #f1f5f9' }}>
                <td style={celula}>{p.ano}</td>
                <td style={celula}>{REGIMES[p.regime_tributario]}</td>
                <td style={celula}>
                  {p.pct_credito_presumido == null ? '—' : `${p.pct_credito_presumido}%`}
                </td>
                <td style={celula}>{p.observacao || ''}</td>
                <td style={celula}>
                  {podeExcluir && (
                    <button
                      type="button"
                      className="glass-btn secondary"
                      onClick={() => remover(p.id)}
                    >
                      Remover
                    </button>
                  )}
                </td>
              </tr>
            ))}
          </tbody>
        </table>

        <h4 style={{ margin: '18px 0 8px', fontSize: 13 }}>
          Apuração (a validar){loading ? ' — carregando…' : ''}
        </h4>
        <table style={{ width: '100%', borderCollapse: 'collapse' }}>
          <thead>
            <tr style={{ borderBottom: '1px solid #e2e8f0' }}>
              <th style={celula}>Nota</th>
              <th style={celula}>Fornecedor</th>
              <th style={celula}>Entrada</th>
              <th style={celula}>Destacado no XML</th>
              <th style={celula}>Crédito apurável</th>
              <th style={celula}>Crédito presumido</th>
              <th style={celula}>Situação</th>
            </tr>
          </thead>
          <tbody>
            {linhas.length === 0 && (
              <tr>
                <td style={celula} colSpan={7}>
                  Nenhuma nota com XML de impostos ou de produtor rural PF parametrizada.
                </td>
              </tr>
            )}
            {linhas.map((l) => (
              <tr key={l.nota_id} style={{ borderBottom: '1px solid #f1f5f9' }}>
                <td style={celula}>{l.numero_nota}</td>
                <td style={celula}>
                  {l.fornecedor || '—'}
                  {l.produtor_rural_pf ? ' (produtor PF)' : ''}
                </td>
                <td style={celula}>{l.data_entrada}</td>
                <td style={celula}>{brl(l.total_destacado)}</td>
                <td style={celula}>{brl(l.credito_destacado_apuravel)}</td>
                <td style={celula}>{brl(l.credito_presumido)}</td>
                <td style={celula}>{l.situacao}</td>
              </tr>
            ))}
          </tbody>
          {linhas.length > 0 && (
            <tfoot>
              <tr style={{ fontWeight: 700 }}>
                <td style={celula} colSpan={3}>
                  Total ({linhas.length} nota{linhas.length > 1 ? 's' : ''})
                </td>
                <td style={celula}>{brl(totais.destacado)}</td>
                <td style={celula}>{brl(totais.apuravel)}</td>
                <td style={celula}>{brl(totais.presumido)}</td>
                <td style={celula} />
              </tr>
            </tfoot>
          )}
        </table>

        <div style={{ display: 'flex', justifyContent: 'flex-end', marginTop: 16 }}>
          <button type="button" className="glass-btn secondary" onClick={onClose}>
            Fechar
          </button>
        </div>
      </div>
    </div>
  );
};
