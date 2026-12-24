import React, { useEffect } from 'react';
import { useQueryClient } from '@tanstack/react-query';
import { useTenantCore } from '../../contexts/TenantContext';
import { useFilaPendencias } from '../../pages/Fleet/hooks/useFilaPendencias';
import {
  CONSULTAS_DA_FROTA,
  enviarAbastecimento,
  enviarApontamento,
  enviarChecklist,
  enviarDefeito,
  filaAbastecimento,
  filaApontamentosOffline,
  filaChecklist,
  filaDefeitos,
} from '../../pages/Fleet/utils/filasFrota';

const INTERVALO_REENVIO_MS = 2 * 60 * 1000;

/**
 * FRO-03: o que foi lançado sem sinal na Frota sobe sozinho, com qualquer tela aberta: ao abrir o app,
 * ao voltar o sinal, ao voltar para o app e a cada 2 minutos (sinal fraco não avisa que voltou).
 */
export const FilasDaFrota: React.FC = () => {
  const { activeTenantId: tenantId } = useTenantCore();
  const queryClient = useQueryClient();
  const aoEntregar = () =>
    CONSULTAS_DA_FROTA.forEach((k) => queryClient.invalidateQueries({ queryKey: [k] }));

  // checklist primeiro: o defeito que bloqueia a máquina não espera o resto da fila
  const checklists = useFilaPendencias({
    fila: filaChecklist,
    tenantId,
    enviar: enviarChecklist,
    aoEntregar,
    rotulo: 'checklists',
    onde: 'Frota > Checklist',
  });
  const defeitos = useFilaPendencias({
    fila: filaDefeitos,
    tenantId,
    enviar: enviarDefeito,
    aoEntregar,
    rotulo: 'avisos de defeito',
    onde: 'Frota no campo',
  });
  const abastecimentos = useFilaPendencias({
    fila: filaAbastecimento,
    tenantId,
    enviar: enviarAbastecimento,
    aoEntregar,
    rotulo: 'abastecimentos',
    onde: 'Frota no campo ou Abastecimentos',
  });
  const apontamentos = useFilaPendencias({
    fila: filaApontamentosOffline,
    tenantId,
    enviar: enviarApontamento,
    aoEntregar,
    rotulo: 'apontamentos',
    onde: 'Frota no campo ou Apontamento de uso',
  });

  const filas = [checklists, defeitos, abastecimentos, apontamentos];
  const pendentes = filas.reduce((n, f) => n + f.pendentes, 0);
  const enviar = () => {
    if (navigator.onLine) {
      filas.forEach((f) => void f.tentarDeNovo());
    }
  };
  const enviarRef = React.useRef(enviar);
  useEffect(() => {
    enviarRef.current = enviar;
  });
  useEffect(() => {
    if (pendentes === 0) {
      return;
    }
    const aoVoltarAba = () => {
      if (document.visibilityState === 'visible') {
        enviarRef.current();
      }
    };
    const timer = window.setInterval(() => enviarRef.current(), INTERVALO_REENVIO_MS);
    document.addEventListener('visibilitychange', aoVoltarAba);
    return () => {
      window.clearInterval(timer);
      document.removeEventListener('visibilitychange', aoVoltarAba);
    };
  }, [pendentes]);

  return null;
};
