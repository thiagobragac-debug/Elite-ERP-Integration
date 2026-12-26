import React, { useId } from 'react';
import { perguntar } from '../../lib/dialogos';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { supabase } from '../../lib/supabase';
import { useEnvioUnico } from '../../hooks/useEnvioUnico';
import { useTenant } from '../../contexts/TenantContext';

interface Tecnico {
  id: string;
  nome: string;
  registro_profissional: string | null;
}

/**
 * Técnico, inseminador ou veterinário pelo cadastro (`responsaveis_tecnicos`). Nome novo pode ser
 * cadastrado na hora; o evento guarda o nome, então os relatórios agrupam pelo mesmo texto.
 */
export const CampoTecnico: React.FC<{
  value: string;
  onChange: (nome: string) => void;
  placeholder?: string;
}> = ({ value, onChange, placeholder = 'Escolha no cadastro ou digite o nome' }) => {
  const lista = useId();
  const { activeTenantId } = useTenant();
  const queryClient = useQueryClient();
  const { data: tecnicos = [] } = useQuery({
    queryKey: ['responsaveis_tecnicos_campo', activeTenantId],
    enabled: !!activeTenantId,
    queryFn: async () => {
      const { data, error } = await (supabase as any)
        .from('responsaveis_tecnicos')
        .select('id, nome, registro_profissional')
        .eq('tenant_id', activeTenantId)
        .eq('ativo', true)
        .is('deleted_at', null)
        .order('nome');
      if (error) {
        throw error;
      }
      return (data ?? []) as Tecnico[];
    },
  });
  const nome = String(value || '').trim();
  const novo = !!nome && !tecnicos.some((t) => t.nome.toLowerCase() === nome.toLowerCase());

  const { enviar, ocupado } = useEnvioUnico();
  const cadastrar = async () => {
    const registro = await perguntar(`CRMV ou registro de ${nome} (opcional):`);
    if (registro === null) {
      return;
    }
    const { error } = await (supabase as any).from('responsaveis_tecnicos').insert({
      tenant_id: activeTenantId,
      nome,
      registro_profissional: registro.trim() || null,
    });
    if (error) {
      toast.error(`Não consegui cadastrar: ${error.message}`);
      return;
    }
    toast.success('Responsável técnico cadastrado.');
    queryClient.invalidateQueries({ queryKey: ['responsaveis_tecnicos_campo'] });
  };

  return (
    <>
      <input
        className="tauze-input"
        type="text"
        list={lista}
        placeholder={placeholder}
        value={value}
        onChange={(e) => onChange(e.target.value)}
      />
      <datalist id={lista}>
        {tecnicos.map((t) => (
          <option key={t.id} value={t.nome}>
            {t.registro_profissional ?? ''}
          </option>
        ))}
      </datalist>
      {novo && (
        <button
          type="button"
          disabled={ocupado('tecnico')}
          onClick={() => enviar('tecnico', cadastrar)}
          style={{
            background: 'none',
            border: 'none',
            padding: '4px 0',
            fontSize: 12,
            fontWeight: 700,
            color: 'hsl(var(--brand))',
            cursor: 'pointer',
            textAlign: 'left',
          }}
        >
          Cadastrar “{nome}” como responsável técnico
        </button>
      )}
    </>
  );
};
