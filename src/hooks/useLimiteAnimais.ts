import { useQuery } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { useTenantFarm } from '../contexts/TenantContext';

/** Chave da leitura do limite: quem muda a conta de animais manda reler por ela. */
export const CHAVE_DO_LIMITE = 'limite_animais_status';

/** Uso de uma criação, como `limite_animais_status` devolve. Limite 0 com `incluida` = sem limite. */
interface UsoDaCriacao {
  criacao?: string;
  nome?: string;
  /** false: o plano não inclui a criação, e o limite 0 é zero mesmo. */
  incluida?: boolean;
  limite?: number;
  atual?: number;
  acima?: boolean;
  cadastro_bloqueado?: boolean;
}

export interface StatusLimite extends UsoDaCriacao {
  /** Uma linha por criação com animal no rebanho. Os campos de fora são os do gado. */
  criacoes?: UsoDaCriacao[];
}

export interface LimiteAnimais {
  criacao: string;
  atual: number;
  limite: number;
  /** 'bloqueado': cadastro e compra param; 'tolerancia': passou, mas ainda aceita; 'perto': de 90% ao limite. */
  situacao: 'bloqueado' | 'tolerancia' | 'perto';
  titulo: string;
  texto: string;
}

export interface LinhaDeAnimais {
  criacao: string;
  nome: string;
  usados: number;
  /** 0 = sem limite no plano, a não ser que `foraDoPlano`. */
  limite: number;
  foraDoPlano: boolean;
  /** Parte do limite já usada: 1 = cheio. Fora do plano vem antes de todas; sem limite, por último. */
  fracao: number;
}

const GADO = 'bovinos';
const n = (v: number) => v.toLocaleString('pt-BR');

/** Só devolve algo quando há o que avisar: 90% do plano em diante. */
export function lerLimite(s: UsoDaCriacao | null | undefined): LimiteAnimais | null {
  const atual = Number(s?.atual);
  const limite = Number(s?.limite);
  if (!s || !Number.isFinite(atual)) {
    return null;
  }
  const criacao = s.criacao || GADO;
  const outra = criacao === GADO ? '' : (s.nome ?? criacao);
  if (s.incluida === false && atual > 0) {
    return {
      criacao,
      atual,
      limite: 0,
      situacao: 'bloqueado',
      titulo: `${outra || 'Bovinos'} fora do plano`,
      texto: `${n(atual)} em ${outra || 'Bovinos'}: o seu plano não inclui esta criação.`,
    };
  }
  if (!(limite > 0) || atual < limite * 0.9) {
    return null;
  }
  const uso = outra
    ? `${n(atual)} de ${n(limite)} em ${outra}`
    : `${n(atual)} de ${n(limite)} animais do plano`;
  const qual = outra ? `: ${outra}` : '';
  if (s.cadastro_bloqueado) {
    return {
      criacao,
      atual,
      limite,
      situacao: 'bloqueado',
      titulo: `Limite de animais atingido${qual}`,
      texto: `${uso}. Cadastro e compra bloqueados; nascimento continua.`,
    };
  }
  if (s.acima) {
    return {
      criacao,
      atual,
      limite,
      situacao: 'tolerancia',
      titulo: `Acima do limite de animais${qual}`,
      texto: `${uso}. Ainda aceita cadastro, dentro da tolerância.`,
    };
  }
  return {
    criacao,
    atual,
    limite,
    situacao: 'perto',
    titulo: `Limite de animais perto do fim${qual}`,
    texto: outra ? `${uso}.` : `${uso} em uso.`,
  };
}

/** Uso de cada criação, da mais perto do limite para a mais folgada. Rebanho vazio devolve o gado zerado. */
export function linhasDeAnimais(s: StatusLimite | null | undefined): LinhaDeAnimais[] {
  if (!s) {
    return [];
  }
  const criacoes = s.criacoes?.length ? s.criacoes : [s];
  return criacoes
    .map((c) => {
      const usados = Number(c.atual) || 0;
      const limite = Number(c.limite) || 0;
      const foraDoPlano = c.incluida === false;
      return {
        criacao: c.criacao || GADO,
        nome: c.nome ?? 'Bovinos',
        usados,
        limite,
        foraDoPlano,
        fracao: foraDoPlano ? Infinity : limite > 0 ? usados / limite : -1,
      };
    })
    .sort((a, b) => (a.fracao === b.fracao ? 0 : b.fracao - a.fracao));
}

/** Um aviso por criação, na mesma ordem: nunca um somado. */
export function lerLimites(s: StatusLimite | null | undefined): LimiteAnimais[] {
  if (!s) {
    return [];
  }
  const ordem = linhasDeAnimais(s).map((l) => l.criacao);
  return (s.criacoes?.length ? s.criacoes : [s])
    .map(lerLimite)
    .filter((a): a is LimiteAnimais => a !== null)
    .sort((a, b) => ordem.indexOf(a.criacao) - ordem.indexOf(b.criacao));
}

const useStatusDoLimite = (sempreNovo = false) => {
  const { activeTenantId } = useTenantFarm();
  return useQuery({
    queryKey: [CHAVE_DO_LIMITE, activeTenantId],
    enabled: !!activeTenantId,
    staleTime: 60_000,
    refetchOnMount: sempreNovo ? 'always' : true,
    queryFn: async () => {
      const { data: res, error } = await supabase.rpc('limite_animais_status');
      return error ? null : ((res ?? null) as StatusLimite | null);
    },
  });
};

/** Avisos do limite de animais: alimentam o sino e o selo ao lado do título "Animais", nunca uma faixa na tela. */
export const useLimiteAnimais = (): LimiteAnimais[] => lerLimites(useStatusDoLimite().data);

/** Uso do plano por criação, para a Assinatura. `falhou`: o servidor não respondeu, e zero seria mentira. */
export const useUsoDosAnimais = () => {
  const { data, isLoading, isError, refetch } = useStatusDoLimite(true);
  return {
    linhas: linhasDeAnimais(data),
    carregando: isLoading,
    falhou: isError || data === null,
    refetch,
  };
};
