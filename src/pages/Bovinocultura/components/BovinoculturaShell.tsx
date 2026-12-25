import { concordar } from '../../../lib/concordar';
import React, { useEffect, useMemo } from 'react';
import { Outlet, useLocation } from 'react-router-dom';
import { useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { useTenantCore, useTenantFarm } from '../../../contexts/TenantContext';
import { useCriacao } from '../../../hooks/useCriacao';
import { CriacaoDaRotaContext, useCriacaoDaRota } from '../../../lib/criacaoDaRota';
import { harasContratado } from '../../../utils/haras';
import { nomeDaEspecie, telaForaDaEspecie } from '../../../constants/telasPorEspecie';
import { TelaForaDaCriacao } from './TelaForaDaCriacao';
import { liberarQuarentenaVencida } from '../PurchaseManagement/utils/quarentena';

/**
 * Casca das rotas de Bovinocultura.
 *
 * Libera a quarentena vencida ao entrar em QUALQUER tela do módulo. Antes isso só rodava ao abrir
 * Compras ou Animais: quem ia direto para Pesagem, Sanidade ou Embarques via os animais ainda em
 * QUARENTENA dias depois do fim do prazo (e o embarque os recusava). É o único lugar que chama; a função
 * só vai ao banco uma vez por dia, ou depois de uma gravação que possa mudar a quarentena.
 */
export const BovinoculturaShell: React.FC = () => {
  const { activeTenantId } = useTenantFarm();
  const queryClient = useQueryClient();
  const { pathname } = useLocation();
  const { tenant } = useTenantCore();
  const daRota = useCriacaoDaRota();
  // com o Haras contratado, os cavalos saem do seletor do Rebanho; no Campo eles continuam na lista do peão
  const semCavalos =
    !daRota.fixa && harasContratado(tenant) && !pathname.startsWith('/rebanho/campo');
  const criacao = useMemo(
    () => (semCavalos ? { ...daRota, fora: 'equino' } : daRota),
    [semCavalos, daRota]
  );
  const { escolhida } = useCriacao(criacao.fora);

  useEffect(() => {
    if (!activeTenantId) {
      return;
    }
    liberarQuarentenaVencida(activeTenantId).then((n) => {
      if (n <= 0) {
        return;
      }
      toast.success(concordar(`${n} animal(is) saíram da quarentena e voltaram a ATIVO.`));
      queryClient.invalidateQueries({ queryKey: ['report'] });
      queryClient.invalidateQueries({ queryKey: ['animal'] });
      queryClient.invalidateQueries({ queryKey: ['animais'] });
      queryClient.invalidateQueries({ queryKey: ['animais_embarque'] });
    });
  }, [activeTenantId, pathname, queryClient]);

  const fora = telaForaDaEspecie(pathname, escolhida);
  return (
    <CriacaoDaRotaContext.Provider value={criacao}>
      {fora ? <TelaForaDaCriacao tela={fora} criacao={nomeDaEspecie(escolhida)} /> : <Outlet />}
    </CriacaoDaRotaContext.Provider>
  );
};
