import { useEffect, useRef } from 'react';
import { useTenant } from '../contexts/TenantContext';

/**
 * Cadastro novo já vem com a fazenda (V-16): a que está aberta no menu ou, quando só existe uma, ela mesma.
 * Não conta como digitação: `aplicar` não deve trocar uma fazenda já escolhida.
 */
export function useFazendaPadrao({
  ativo,
  fazendas,
  aplicar,
}: {
  ativo: boolean;
  fazendas: { id: string | number }[];
  aplicar: (fazendaId: string) => void;
}): void {
  const { activeFarm, isGlobalMode } = useTenant();
  const aberta = isGlobalMode ? '' : String(activeFarm?.id ?? '');
  const unica = fazendas.length === 1 ? String(fazendas[0].id) : '';
  const padrao = aberta || unica;
  const aplicarRef = useRef(aplicar);
  useEffect(() => {
    aplicarRef.current = aplicar;
  });
  useEffect(() => {
    if (ativo && padrao) {
      aplicarRef.current(padrao);
    }
  }, [ativo, padrao]);
}
