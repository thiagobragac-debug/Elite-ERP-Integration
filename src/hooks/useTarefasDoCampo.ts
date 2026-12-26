import { useMemo } from 'react';
import { useTenantCore } from '../contexts/TenantContext';
import { LINHAS_DO_CAMPO, TAREFAS_DO_CAMPO, type TarefaDoCampo } from '../constants/tarefasDoCampo';
import { filtrarMenuPorAcesso } from '../utils/menuAcesso';
import { usePermissions } from './usePermissions';

/** Tarefas do Campo que esta pessoa pode lançar, com a mesma regra do menu (perfil e plano). */
export function useTarefasDoCampo(): TarefaDoCampo[] {
  const { tenant } = useTenantCore();
  const { can } = usePermissions();
  return useMemo(() => {
    const [campo] = filtrarMenuPorAcesso([{ title: 'Campo', subItems: LINHAS_DO_CAMPO }], {
      can,
      tenant,
    });
    const liberadas = new Set(campo?.subItems.map((s) => s.href) ?? []);
    return TAREFAS_DO_CAMPO.filter((t) => liberadas.has(t.href));
  }, [can, tenant]);
}
