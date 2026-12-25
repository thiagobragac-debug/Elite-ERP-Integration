import { useCallback, useMemo } from 'react';
import { ESPECIE_DO_CADASTRO } from '../constants/especies';
import { useTenantFarm } from '../contexts/TenantContext';
import { guardarCriacao, useCriacaoGuardada } from '../lib/criacaoEscolhida';
import { useCriacaoDaRota } from '../lib/criacaoDaRota';
import { especiesDaFazenda } from '../utils/especiesDaFazenda';

interface Criacao {
  /** Criações da fazenda aberta; em "Todas as fazendas", as de todas elas. */
  especies: string[];
  escolhida: string;
  /** O que vai para as consultas. null = a fazenda só tem gado, e nada precisa ser filtrado. */
  especieId: string | null;
  escolher: (especieId: string) => void;
}

/**
 * Criação aberta nas telas do Rebanho. Escolha guardada que a fazenda não tem mais volta para a primeira.
 * `foraDoMenu`: criação com área própria (cavalos, com o Haras contratado), para quem está fora das rotas dela.
 */
export const useCriacao = (foraDoMenu?: string): Criacao => {
  const daRota = useCriacaoDaRota();
  const fixa = daRota.fixa;
  const fora = foraDoMenu ?? daRota.fora;
  const { activeFarm, activeFarmId, activeTenantId, farms, isGlobalMode } = useTenantFarm();
  const conta = activeTenantId ?? null;
  const fazenda = isGlobalMode ? null : (activeFarmId ?? null);
  const guardada = useCriacaoGuardada(conta, fazenda);

  const daFazenda = useMemo(() => {
    if (fixa) {
      return [fixa];
    }
    const visiveis = isGlobalMode ? (farms ?? []) : [activeFarm];
    const todas = visiveis.flatMap((f) => especiesDaFazenda(f?.especies));
    return todas.length > 0 ? [...new Set(todas)] : especiesDaFazenda();
  }, [isGlobalMode, farms, activeFarm, fixa]);
  const especies = useMemo(() => {
    const resto = daFazenda.filter((e) => e !== fora);
    // fazenda só de cavalos: Pastos, Compras e Embarques continuam no Rebanho
    return resto.length > 0 ? resto : daFazenda;
  }, [daFazenda, fora]);

  const escolhida = guardada && especies.includes(guardada) ? guardada : especies[0];
  // gado e cavalos no Haras: o seletor some, mas o filtro fica, senão os cavalos entram nas contas do gado
  const soGado = daFazenda.length === 1 && escolhida === ESPECIE_DO_CADASTRO.especie_id;
  const escolher = useCallback(
    (id: string) => guardarCriacao(conta, fazenda, id),
    [conta, fazenda]
  );

  return { especies, escolhida, especieId: soGado ? null : escolhida, escolher };
};
