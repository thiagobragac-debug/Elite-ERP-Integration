type Pode = (modulo: string, acao: 'read' | 'write' | 'approve' | 'delete') => boolean;

/** Módulos cuja ação "aprovar" decide itens da fila de alçada (o servidor usa o mesmo mapa). */
export const MODULOS_DE_ALCADA = ['financeiro', 'compras', 'comercial_pedidos'] as const;

/** Vê a Central de Aprovações quem aprova em algum módulo de alçada ou configura a empresa. */
export const podeAprovarAlgo = (can: Pode): boolean =>
  can('admin_config', 'write') || MODULOS_DE_ALCADA.some((modulo) => can(modulo, 'approve'));
