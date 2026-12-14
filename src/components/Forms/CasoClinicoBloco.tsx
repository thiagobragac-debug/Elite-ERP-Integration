import React from 'react';
import { useQuery } from '@tanstack/react-query';
import { Stethoscope } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { formatDateBR } from '../../utils/date';

export interface CasoClinicoValor {
  modo: 'nenhum' | 'novo' | 'continuar';
  casoId: string;
  doencaId: string;
  gravidade: string;
  descricao: string;
}

export const CASO_VAZIO: CasoClinicoValor = {
  modo: 'nenhum',
  casoId: '',
  doencaId: '',
  gravidade: '1',
  descricao: '',
};

/** SAN-08: no tratamento clínico de UM animal, abre um caso (doença, gravidade) ou continua o caso aberto. */
export const CasoClinicoBloco: React.FC<{
  animalId: string;
  value: CasoClinicoValor;
  onChange: (v: CasoClinicoValor) => void;
}> = ({ animalId, value, onChange }) => {
  const { activeTenantId } = useTenant();
  const db = supabase as any;
  const doencas = useQuery({
    queryKey: ['sanidade_doencas', activeTenantId],
    enabled: !!activeTenantId,
    staleTime: 60_000,
    queryFn: async () => {
      const { data, error } = await db
        .from('sanidade_doencas')
        .select('id, nome, grupo')
        .eq('ativo', true)
        .order('nome');
      if (error) {
        throw error;
      }
      return (data ?? []) as { id: string; nome: string; grupo: string }[];
    },
  });
  const abertos = useQuery({
    queryKey: ['sanidade_casos_abertos', activeTenantId, animalId],
    enabled: !!activeTenantId && !!animalId,
    queryFn: async () => {
      const { data, error } = await db
        .from('sanidade_casos')
        .select('id, data_inicio, gravidade, status, doenca:sanidade_doencas(nome)')
        .eq('animal_id', animalId)
        .in('status', ['ABERTO', 'CRONICO'])
        .order('data_inicio', { ascending: false });
      if (error) {
        throw error;
      }
      return (data ?? []) as any[];
    },
  });
  const casosAbertos = abertos.data ?? [];

  return (
    <div
      className="tauze-field-group"
      style={{
        border: '1px solid hsl(var(--border))',
        borderRadius: 12,
        padding: 12,
        display: 'grid',
        gap: 10,
      }}
    >
      <label className="tauze-label">
        <Stethoscope size={14} /> Caso clínico (por que está tratando)
      </label>
      <select
        className="tauze-input"
        value={value.modo}
        onChange={(e) =>
          onChange({ ...value, modo: e.target.value as CasoClinicoValor['modo'], casoId: '' })
        }
      >
        <option value="nenhum">Não registrar caso clínico</option>
        <option value="novo">Abrir um caso novo</option>
        {casosAbertos.length > 0 && (
          <option value="continuar">Continuar um caso aberto deste animal</option>
        )}
      </select>
      {value.modo === 'novo' && (
        <div className="tauze-input-grid grid-col-3">
          <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
            <label className="tauze-label">Doença / problema</label>
            <select
              className="tauze-input"
              value={value.doencaId}
              onChange={(e) => onChange({ ...value, doencaId: e.target.value })}
            >
              <option value="">Escolha...</option>
              {(doencas.data ?? []).map((d) => (
                <option key={d.id} value={d.id}>
                  {d.nome}
                </option>
              ))}
            </select>
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Gravidade</label>
            <select
              className="tauze-input"
              value={value.gravidade}
              onChange={(e) => onChange({ ...value, gravidade: e.target.value })}
            >
              <option value="1">Leve</option>
              <option value="2">Moderada</option>
              <option value="3">Grave</option>
            </select>
          </div>
          <div className="tauze-field-group" style={{ gridColumn: 'span 3' }}>
            <input
              className="tauze-input"
              placeholder="Sintomas / observação (opcional)"
              value={value.descricao}
              onChange={(e) => onChange({ ...value, descricao: e.target.value })}
            />
          </div>
        </div>
      )}
      {value.modo === 'continuar' && (
        <select
          className="tauze-input"
          value={value.casoId}
          onChange={(e) => onChange({ ...value, casoId: e.target.value })}
        >
          <option value="">Escolha o caso...</option>
          {casosAbertos.map((c) => (
            <option key={c.id} value={c.id}>
              {c.doenca?.nome ?? 'Sem doença informada'} · desde {formatDateBR(c.data_inicio)}
            </option>
          ))}
        </select>
      )}
    </div>
  );
};
