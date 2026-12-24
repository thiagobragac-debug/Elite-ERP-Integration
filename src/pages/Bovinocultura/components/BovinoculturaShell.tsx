import { concordar } from '../../../lib/concordar';
import React, { useEffect } from 'react';
import { Outlet } from 'react-router-dom';
import { useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { useTenantFarm } from '../../../contexts/TenantContext';
import { LimiteAnimaisBanner } from './LimiteAnimaisBanner';
import { liberarQuarentenaVencida } from '../PurchaseManagement/utils/quarentena';

/**
 * Casca das rotas de Bovinocultura.
 *
 * Libera a quarentena vencida ao entrar em QUALQUER tela do módulo. Antes isso só rodava ao abrir
 * Compras ou Animais: quem ia direto para Pesagem, Sanidade ou Embarques via os animais ainda em
 * QUARENTENA dias depois do fim do prazo (e o embarque os recusava).
 */
export const BovinoculturaShell: React.FC = () => {
  const { activeTenantId } = useTenantFarm();
  const queryClient = useQueryClient();

  useEffect(() => {
    if (!activeTenantId) {
      return;
    }
    let cancelado = false;
    liberarQuarentenaVencida(activeTenantId).then((n) => {
      if (cancelado || n <= 0) {
        return;
      }
      toast.success(concordar(`${n} animal(is) saíram da quarentena e voltaram a ATIVO.`));
      queryClient.invalidateQueries({ queryKey: ['report'] });
      queryClient.invalidateQueries({ queryKey: ['animais'] });
      queryClient.invalidateQueries({ queryKey: ['animais_embarque'] });
    });
    return () => {
      cancelado = true;
    };
  }, [activeTenantId, queryClient]);

  return (
    <>
      <LimiteAnimaisBanner />
      <Outlet />
    </>
  );
};
