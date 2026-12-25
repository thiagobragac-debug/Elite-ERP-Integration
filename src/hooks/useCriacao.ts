import { useCallback, useMemo } from 'react';
import { ESPECIE_DO_CADASTRO } from '../constants/especies';
import { useTenantFarm } from '../contexts/TenantContext';
import { guardarCriacao, useCriacaoGuardada } from '../lib/criacaoEscolhida';
import { especiesDaFazenda } from '../utils/especiesDaFazenda';

interface Criacao {
  /** Criações da fazenda aberta; em "Todas as fazendas", as de todas elas. */
  especies: string[];
  escolhida: string;
  /** O que vai para as consultas. null = a fazenda só tem gado, e nada precisa ser filtrado. */
  especieId: string | null;
  escolher: (especieId: string) => void;
}

/** Criação aberta nas telas do Rebanho. Escolha guardada que a fazenda não tem mais volta para a primeira. */
export const useCriacao = (): Criacao => {
  const { activeFarm, activeFarmId, activeTenantId, farms, isGlobalMode } = useTenantFarm();
  const conta = activeTenantId ?? null;
  const fazenda = isGlobalMode ? null : (activeFarmId ?? null);
  const guardada = useCriacaoGuardada(conta, fazenda);

  const especies = useMemo(() => {
    const visiveis = isGlobalMode ? (farms ?? []) : [activeFarm];
    const todas = visiveis.flatMap((f) => especiesDaFazenda(f?.especies));
    return todas.length > 0 ? [...new Set(todas)] : especiesDaFazenda();
  }, [isGlobalMode, farms, activeFarm]);

  const escolhida = guardada && especies.includes(guardada) ? guardada : especies[0];
  const soGado = especies.length === 1 && escolhida === ESPECIE_DO_CADASTRO.especie_id;
  const escolher = useCallback(
    (id: string) => guardarCriacao(conta, fazenda, id),
    [conta, fazenda]
  );

  return { especies, escolhida, especieId: soGado ? null : escolhida, escolher };
};
