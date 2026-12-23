import { isValidCPF, isValidCNPJ } from './validators';

export { isValidCPF, isValidCNPJ };
/**
 * Valida se uma string é um UUID válido (v4 ou similar).
 * Essencial para evitar erros "invalid input syntax for type uuid" no Supabase.
 */
export const isValidUUID = (uuid: string | null | undefined): boolean => {
  if (!uuid) {
    return false;
  }

  const uuidRegex = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
  return uuidRegex.test(uuid);
};

/**
 * Filtra parâmetros de consulta para garantir que apenas UUIDs válidos sejam enviados.
 * Retorna null se o ID for inválido.
 */
export const cleanUUID = (id: string | null | undefined): string | null => {
  if (isValidUUID(id)) {
    return id as string;
  }
  return null;
};
export const isValidDocument = (doc: string): boolean => {
  const clean = doc.replace(/[^\d]+/g, '');
  if (!clean) {
    return true;
  } // Let required validation handle empty fields if necessary
  if (clean.length === 11) {
    return isValidCPF(clean);
  }
  if (clean.length === 14) {
    return isValidCNPJ(clean);
  }
  return false;
};

/**
 * Valida se uma string é um email válido.
 * Usa regex padrão para validação de email.
 */
export const isValidEmail = (email: string): boolean => {
  if (!email) {
    return false;
  }
  const emailRegex = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
  return emailRegex.test(email.trim());
};

/**
 * Valida se uma string é um telefone brasileiro válido.
 * Aceita formatos: (XX) XXXXX-XXXX, (XX) XXXX-XXXX, ou apenas números (10 ou 11 dígitos).
 */
export const isValidPhone = (phone: string): boolean => {
  if (!phone) {
    return false;
  }
  const cleanPhone = phone.replace(/[^\d]+/g, '');
  // Telefone fixo: 10 dígitos (XX) XXXX-XXXX
  // Celular: 11 dígitos (XX) XXXXX-XXXX
  return cleanPhone.length === 10 || cleanPhone.length === 11;
};
