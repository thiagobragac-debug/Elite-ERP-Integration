import { useEffect, useRef } from 'react';
import { useQueryClient } from '@tanstack/react-query';
import { useTenantCore } from '../../contexts/TenantContext';
import { formatDateBR } from '../../utils/date';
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
import type { PendenciaDeEnvio } from './pendenciasContexto';

const INTERVALO_REENVIO_MS = 2 * 60 * 1000;

const doDia = (dia: unknown) => (dia ? ` de ${formatDateBR(String(dia))}` : '');

/**
 * FRO-03: o que foi lançado sem sinal nas máquinas sobe sozinho, com qualquer tela aberta: ao abrir o
 * app, ao voltar o sinal, ao voltar para o app e a cada 2 minutos (sinal fraco não avisa que voltou).
 */
export function useFilasDaFrota() {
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
  });
  const defeitos = useFilaPendencias({
    fila: filaDefeitos,
    tenantId,
    enviar: enviarDefeito,
    aoEntregar,
    rotulo: 'avisos de defeito',
  });
  const abastecimentos = useFilaPendencias({
    fila: filaAbastecimento,
    tenantId,
    enviar: enviarAbastecimento,
    aoEntregar,
    rotulo: 'abastecimentos',
  });
  const apontamentos = useFilaPendencias({
    fila: filaApontamentosOffline,
    tenantId,
    enviar: enviarApontamento,
    aoEntregar,
    rotulo: 'apontamentos',
  });

  const filas = [checklists, defeitos, abastecimentos, apontamentos];
  const pendentes = filas.reduce((n, f) => n + f.pendentes, 0);
  const enviar = () => {
    if (navigator.onLine) {
      filas.forEach((f) => void f.tentarDeNovo());
    }
  };
  const enviarRef = useRef(enviar);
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

  const CAMPO = '/frota/campo';
  const itens: PendenciaDeEnvio[] = [
    ...checklists.itens.map((i) => ({
      ...comum(i, checklists),
      titulo: `Checklist de máquina${doDia(i.registro.data)}`,
      corrigirEm: '/frota/maquina',
    })),
    ...defeitos.itens.map((i) => ({
      ...comum(i, defeitos),
      titulo: `Defeito em ${i.registro.maquina_nome}${doDia(i.registro.payload.data_inicio)}`,
      corrigirEm: CAMPO,
    })),
    ...abastecimentos.itens.map((i) => ({
      ...comum(i, abastecimentos),
      titulo: `Abastecimento de ${i.registro.maquina_nome}${doDia(i.registro.payload.data)}`,
      corrigirEm: CAMPO,
    })),
    ...apontamentos.itens.map((i) => ({
      ...comum(i, apontamentos),
      titulo: `Uso de máquina${doDia(i.registro.data)}`,
      corrigirEm: CAMPO,
    })),
  ];

  return {
    itens,
    /** Pedido da pessoa: tenta mesmo que o aparelho diga estar sem rede e avisa o resultado. */
    enviarTudo: () => filas.filter((f) => f.pendentes > 0).forEach((f) => void f.enviarTudo()),
  };
}

function comum(
  i: {
    id: string;
    guardadoEm: string;
    tentativas?: number;
    situacao?: string;
    ultimoErro?: string | null;
  },
  fila: { reenviarUm: (id: string) => Promise<void>; descartar: (id: string) => void }
) {
  return {
    id: i.id,
    feitoEm: i.guardadoEm,
    tentativas: i.tentativas ?? 0,
    recusado: i.situacao === 'RECUSADO',
    motivo: i.ultimoErro,
    reenviar: () => fila.reenviarUm(i.id),
    descartar: () => fila.descartar(i.id),
  };
}
