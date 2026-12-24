import { supabase } from '../../../lib/supabase';
import { confirmar } from '../../../lib/dialogos';
import { traduzErroEstoque } from '../../../lib/estoqueErros';
import type { DadosChecklist } from '../hooks/useFleetControls';
import { codigoDaRegra, criarFilaOffline, ehChaveDuplicada, lancarSeErro } from './filaOffline';

/**
 * Filas do aparelho da Frota: um lugar só para o escritório, o campo e o envio automático.
 * As chaves são as mesmas de sempre: o que já estava guardado no aparelho continua valendo.
 */

/**
 * Abastecimento guardado no aparelho (PCT-28 · FRO-09). O id nasce no aparelho: se o envio chegou ao
 * servidor mas a resposta se perdeu, o reenvio responde "já gravado" e não baixa o tanque de novo.
 */
export interface AbastecimentoGuardado {
  id: string;
  rpc: 'registrar_abastecimento' | 'registrar_abastecimento_com_titulo';
  payload: Record<string, any>;
  maquina_nome: string;
}
export const filaAbastecimento = criarFilaOffline<AbastecimentoGuardado>(
  'frota_abastecimento_fila'
);

export async function enviarAbastecimento(g: AbastecimentoGuardado): Promise<void> {
  const res = await supabase.rpc(g.rpc, { payload: g.payload });
  try {
    lancarSeErro(res);
    if (res.data && (res.data as any).success === false) {
      throw Object.assign(new Error((res.data as any).error || 'Erro ao registrar abastecimento'), {
        code: 'P0001',
      });
    }
  } catch (err: any) {
    err.regra = codigoDaRegra(err.message);
    err.message = traduzErroEstoque(err.message);
    throw err;
  }
}

/** PCT-36 (FRO-11): combustível diferente do cadastro da máquina pede confirmação. null = desistiu. */
export async function salvarAbastecimento<R>(
  salvar: (g: AbastecimentoGuardado) => Promise<R>,
  g: AbastecimentoGuardado
): Promise<R | null> {
  try {
    return await salvar(g);
  } catch (err: any) {
    if (err?.regra !== 'COMBUSTIVEL_DIVERGENTE') {
      throw err;
    }
    return (await confirmar(err.message))
      ? salvar({ ...g, payload: { ...g.payload, confirmar_combustivel: true } })
      : null;
  }
}

/** Defeito avisado do campo: vira ordem de serviço corretiva. O id do aparelho impede a OS repetida. */
export interface DefeitoGuardado {
  id: string;
  payload: Record<string, any>;
  maquina_nome: string;
}
export const filaDefeitos = criarFilaOffline<DefeitoGuardado>('frota_defeitos_fila');

export async function enviarDefeito(d: DefeitoGuardado): Promise<void> {
  const res = await supabase.rpc('salvar_manutencao_frota', {
    payload: { ...d.payload, novo_id: d.id },
  });
  lancarSeErro(res);
  if (res.data && (res.data as any).success === false) {
    throw Object.assign(new Error((res.data as any).error || 'não foi possível abrir a OS.'), {
      code: 'P0001',
    });
  }
}

export const filaApontamentosOffline = criarFilaOffline<Record<string, unknown> & { id: string }>(
  'frota_apontamentos_fila'
);

export async function enviarApontamento(registro: Record<string, unknown>): Promise<void> {
  lancarSeErro(await supabase.from('frota_apontamentos').insert([registro]));
}

export type ChecklistGuardado = DadosChecklist & { tenant_id: string };
export const filaChecklist = criarFilaOffline<ChecklistGuardado>('frota_checklist_fila');

/** A fazenda do checklist é a da máquina, não a que está aberta na tela quando a fila sobe. */
export async function enviarChecklist(d: ChecklistGuardado): Promise<void> {
  const res = await supabase.from('frota_checklists').insert([
    {
      id: d.id,
      tenant_id: d.tenant_id,
      fazenda_id: d.fazenda_id ?? null,
      maquina_id: d.maquina_id,
      data: d.data,
      operador: d.operador,
      leitura_medidor: d.leitura_medidor,
      ...(d.leitura_motivo ? { leitura_motivo: d.leitura_motivo } : {}),
      itens: d.itens,
      observacao: d.observacao,
    } as never,
  ]);
  if (res.error && !ehChaveDuplicada(res.error)) {
    lancarSeErro(res);
  }
}

/** Consultas que mudam quando um registro guardado chega ao servidor. */
export const CONSULTAS_DA_FROTA = [
  'fuel_logs',
  'fleet_dashboard',
  'fleet_fuel_kpis',
  'fuelStats',
  'machines',
  'machine_costs',
  'maintenance_orders',
  'maintenance_board',
  'frota_maquinas_opcoes',
  'campo_leitura',
  'frota_apontamentos',
  'frota_apontamento_opcoes',
  'frota_rateio',
  'frota_conciliacao',
  'frota_checklists',
  'frota-avisos',
  'inventory_products',
  'movements',
];
