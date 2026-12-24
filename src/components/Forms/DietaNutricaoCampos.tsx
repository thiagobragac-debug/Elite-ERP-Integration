import React, { useEffect, useState } from 'react';
import { supabase } from '../../lib/supabase';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { cronogramaAdaptacao, type NutricaoDieta } from '../../utils/dietaNutricao';
import { CampoNumero } from '../Form/CampoNumero';

export type NutricaoForm = Record<
  'categoria' | 'peso_kg' | 'gmd_alvo' | 'fdn_pct_ms' | 'volumoso_pct_ms' | 'ureia_pct_ms',
  string
> & { adaptacao: { dieta_id: string; dias: string }[] };

export const NUTRICAO_VAZIA: NutricaoForm = {
  categoria: '',
  peso_kg: '',
  gmd_alvo: '',
  fdn_pct_ms: '',
  volumoso_pct_ms: '',
  ureia_pct_ms: '',
  adaptacao: [],
};

export function paraForm(n: NutricaoDieta | null | undefined): NutricaoForm {
  const t = (v: unknown) => (v === null || v === undefined ? '' : String(v));
  return {
    categoria: t(n?.categoria),
    peso_kg: t(n?.peso_kg),
    gmd_alvo: t(n?.gmd_alvo),
    fdn_pct_ms: t(n?.fdn_pct_ms),
    volumoso_pct_ms: t(n?.volumoso_pct_ms),
    ureia_pct_ms: t(n?.ureia_pct_ms),
    adaptacao: (n?.adaptacao ?? []).map((p) => ({ dieta_id: p.dieta_id, dias: String(p.dias) })),
  };
}

const CAMPOS = [
  ['categoria', 'Categoria alvo'],
  ['peso_kg', 'Peso médio (kg)'],
  ['gmd_alvo', 'GMD alvo (kg/dia)'],
  ['fdn_pct_ms', 'FDN (% MS)'],
  ['volumoso_pct_ms', 'Volumoso (% MS)'],
  ['ureia_pct_ms', 'Ureia (% MS)'],
] as const;

interface Props {
  valor: NutricaoForm;
  onChange: (v: NutricaoForm) => void;
  dietaId?: string;
  avisos: string[];
}

/** BOV-B-17: alvo nutricional, fibra, ureia, fase de adaptação e os avisos (nunca bloqueiam). */
export const DietaNutricaoCampos: React.FC<Props> = ({ valor, onChange, dietaId, avisos }) => {
  const { activeTenantId } = useFarmFilter();
  const [dietas, setDietas] = useState<{ id: string; nome: string }[]>([]);

  useEffect(() => {
    let cancelado = false;
    (async () => {
      try {
        const { data } = await supabase
          .from('dietas')
          .select('id, nome')
          .eq('tenant_id', activeTenantId as string)
          .is('deleted_at', null)
          .order('nome');
        if (!cancelado && Array.isArray(data)) {
          setDietas(data as { id: string; nome: string }[]);
        }
      } catch {
        // sem a lista não há passos de adaptação a escolher
      }
    })();
    return () => {
      cancelado = true;
    };
  }, [activeTenantId]);

  const passo = (i: number, patch: { dieta_id?: string; dias?: string }) =>
    onChange({
      ...valor,
      adaptacao: valor.adaptacao.map((p, j) => (j === i ? { ...p, ...patch } : p)),
    });
  const cronograma = cronogramaAdaptacao(
    valor.adaptacao
      .filter((p) => p.dieta_id && Number(p.dias) > 0)
      .map((p) => ({ dieta_id: p.dieta_id, dias: Number(p.dias) })),
    'esta'
  );

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: '12px' }}>
      <div className="tauze-input-grid grid-col-3">
        {CAMPOS.map(([k, rotulo]) => (
          <div key={k} className="tauze-field-group">
            <label className="tauze-label" htmlFor={`dieta-${k}`}>
              {rotulo}
            </label>
            <input
              id={`dieta-${k}`}
              className="tauze-input"
              inputMode={k === 'categoria' ? 'text' : 'decimal'}
              value={valor[k]}
              onChange={(e) => onChange({ ...valor, [k]: e.target.value })}
            />
          </div>
        ))}
      </div>

      <div className="tauze-label">Adaptação antes desta dieta (opcional)</div>
      {valor.adaptacao.map((p, i) => (
        <div key={i} style={{ display: 'flex', gap: 8 }}>
          <select
            className="tauze-input"
            aria-label={`Dieta do passo ${i + 1}`}
            value={p.dieta_id}
            onChange={(e) => passo(i, { dieta_id: e.target.value })}
          >
            <option value="">Dieta do passo {i + 1}</option>
            {dietas
              .filter((d) => d.id !== dietaId)
              .map((d) => (
                <option key={d.id} value={d.id}>
                  {d.nome}
                </option>
              ))}
          </select>
          <CampoNumero
            casas={0}
            className="tauze-input"
            min="1"
            placeholder="Dias"
            aria-label={`Dias do passo ${i + 1}`}
            value={p.dias}
            onChange={(e) => passo(i, { dias: e.target.value })}
          />
          <button
            type="button"
            className="glass-btn secondary"
            onClick={() =>
              onChange({ ...valor, adaptacao: valor.adaptacao.filter((_, j) => j !== i) })
            }
          >
            Remover
          </button>
        </div>
      ))}
      <button
        type="button"
        className="glass-btn secondary"
        onClick={() =>
          onChange({ ...valor, adaptacao: [...valor.adaptacao, { dieta_id: '', dias: '5' }] })
        }
      >
        Adicionar passo de adaptação
      </button>
      {cronograma.length > 1 && (
        <div style={{ fontSize: 12, color: 'hsl(var(--text-muted))' }}>
          Cronograma:{' '}
          {cronograma
            .map((c) =>
              c.ate_dia === null
                ? `do dia ${c.do_dia} em diante, esta dieta`
                : `dias ${c.do_dia} a ${c.ate_dia}, ${dietas.find((d) => d.id === c.dieta_id)?.nome ?? 'passo'}`
            )
            .join('; ')}
        </div>
      )}

      {avisos.length > 0 && (
        <ul
          role="alert"
          style={{
            margin: 0,
            padding: '10px 14px 10px 28px',
            borderRadius: 8,
            background: '#fffbeb',
            border: '1px solid #fde68a',
            color: '#92400e',
            fontSize: 13,
          }}
        >
          {avisos.map((a) => (
            <li key={a}>{a}</li>
          ))}
        </ul>
      )}
    </div>
  );
};
