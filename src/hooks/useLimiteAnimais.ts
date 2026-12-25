import { useQuery } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { useTenantFarm } from '../contexts/TenantContext';

interface StatusLimite {
  limite?: number;
  atual?: number;
  acima?: boolean;
  cadastro_bloqueado?: boolean;
}

export interface LimiteAnimais {
  atual: number;
  limite: number;
  /** 'bloqueado': cadastro e compra param; 'tolerancia': passou, mas ainda aceita; 'perto': de 90% ao limite. */
  situacao: 'bloqueado' | 'tolerancia' | 'perto';
  titulo: string;
  texto: string;
}

const n = (v: number) => v.toLocaleString('pt-BR');

/** Só devolve algo quando há o que avisar: 90% do plano em diante. */
export function lerLimite(s: StatusLimite | null | undefined): LimiteAnimais | null {
  const atual = Number(s?.atual);
  const limite = Number(s?.limite);
  if (!s || !Number.isFinite(atual) || !(limite > 0) || atual < limite * 0.9) {
    return null;
  }
  const uso = `${n(atual)} de ${n(limite)} animais do plano`;
  if (s.cadastro_bloqueado) {
    return {
      atual,
      limite,
      situacao: 'bloqueado',
      titulo: 'Limite de animais atingido',
      texto: `${uso}. Cadastro e compra bloqueados; nascimento continua.`,
    };
  }
  if (s.acima) {
    return {
      atual,
      limite,
      situacao: 'tolerancia',
      titulo: 'Acima do limite de animais',
      texto: `${uso}. Ainda aceita cadastro, dentro da tolerância.`,
    };
  }
  return {
    atual,
    limite,
    situacao: 'perto',
    titulo: 'Limite de animais perto do fim',
    texto: `${uso} em uso.`,
  };
}

/** Limite de animais do plano: alimenta o sino e o selo ao lado do título "Animais", nunca uma faixa na tela. */
export function useLimiteAnimais(): LimiteAnimais | null {
  const { activeTenantId } = useTenantFarm();
  const { data } = useQuery({
    queryKey: ['limite_animais_status', activeTenantId],
    enabled: !!activeTenantId,
    staleTime: 60_000,
    queryFn: async () => {
      const { data: res, error } = await (
        supabase.rpc as unknown as (nome: string) => PromiseLike<{ data: unknown; error: unknown }>
      )('limite_animais_status');
      return error ? null : ((res ?? null) as StatusLimite | null);
    },
  });
  return lerLimite(data);
}
