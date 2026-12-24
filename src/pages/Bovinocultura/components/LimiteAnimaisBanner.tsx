import { concordar } from '../../../lib/concordar';
import React from 'react';
import { Link } from 'react-router-dom';
import { useQuery } from '@tanstack/react-query';
import { AlertTriangle } from 'lucide-react';
import { supabase } from '../../../lib/supabase';
import { useTenantFarm } from '../../../contexts/TenantContext';

interface StatusLimite {
  limite?: number;
  atual?: number;
  excedente?: number;
  acima?: boolean;
  cadastro_bloqueado?: boolean;
}

/**
 * REP-09: acima do limite do plano o nascimento continua sendo gravado; esta faixa avisa o excedente
 * e leva para a contratação de add-on/upgrade. O que fica travado é só a entrada nova (cadastro, compra, importação).
 */
export const LimiteAnimaisBanner: React.FC = () => {
  const { activeTenantId } = useTenantFarm();
  const { data } = useQuery({
    queryKey: ['limite_animais_status', activeTenantId],
    enabled: !!activeTenantId,
    staleTime: 60_000,
    queryFn: async () => {
      const { data: res, error } = await (
        supabase.rpc as unknown as (n: string) => PromiseLike<{ data: unknown; error: unknown }>
      )('limite_animais_status');
      if (error) {
        return null;
      }
      return (res ?? null) as StatusLimite | null;
    },
  });

  if (!data?.acima) {
    return null;
  }
  return (
    <div
      role="alert"
      style={{
        display: 'flex',
        alignItems: 'center',
        gap: '10px',
        padding: '10px 14px',
        margin: '0 0 12px',
        borderRadius: '10px',
        background: 'hsl(38 92% 50% / 0.12)',
        border: '1px solid hsl(38 92% 50% / 0.5)',
        fontSize: '13px',
        fontWeight: 600,
      }}
    >
      <AlertTriangle size={16} />
      <span>
        {concordar(
          `Você passou do limite do plano em ${data.excedente} animal(is) (${data.atual} de ${data.limite}). Os nascimentos continuam sendo registrados, mas novos cadastros e compras ficam bloqueados até contratar um add-on ou mudar de plano.`
        )}
      </span>
      <Link to="/assinatura" style={{ marginLeft: 'auto', whiteSpace: 'nowrap' }}>
        Ver planos e add-ons
      </Link>
    </div>
  );
};
