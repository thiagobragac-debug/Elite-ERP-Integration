import { supabase } from '../lib/supabase';

interface AuditLogOptions {
  tenant_id: string;
  user_id?: string;
  action: string;
  entity: string;
  entity_id?: string;
  description?: string;
  old_data?: any;
  new_data?: any;
  /** Só o dono do SaaS: grava na organização informada (suporte), em vez da própria. */
  direto?: boolean;
}

export const logAudit = async (options: AuditLogOptions) => {
  try {
    if (!options.direto) {
      // Servidor define organização, usuário e e-mail (ninguém forja registro de auditoria).
      const { error: rpcError } = await supabase.rpc('registrar_auditoria', {
        p_action: options.action,
        p_entity: options.entity,
        p_entity_id: options.entity_id ?? null,
        p_description: options.description ?? null,
        p_old: options.old_data ?? null,
        p_new: options.new_data ?? null,
      });
      if (rpcError) {
        console.error('Error logging audit:', rpcError);
        return false;
      }
      return true;
    }
    const { error } = await supabase.from('audit_logs').insert([
      {
        tenant_id: options.tenant_id,
        user_id: options.user_id,
        action: options.action,
        entity: options.entity,
        entity_id: options.entity_id,
        description: options.description,
        old_data: options.old_data,
        new_data: options.new_data,
      },
    ]);

    if (error) {
      console.error('Error logging audit:', error);
      return false;
    }
    return true;
  } catch (err) {
    console.error('Fatal error logging audit:', err);
    return false;
  }
};
