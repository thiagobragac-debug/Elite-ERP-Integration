// PCT-02 · SAAS-14 — dados de cobrança do cliente (CPF/CNPJ, razão social, e-mail financeiro, endereço).
// A regra final vive no banco (tenant_atualizar_dados_cobranca); aqui só se valida antes para poupar a ida ao servidor.
import { isValidCNPJ, isValidCPF } from './validators';

export interface EnderecoCobrancaForm {
  cep: string;
  rua: string;
  numero: string;
  bairro: string;
  cidade: string;
  uf: string;
}

export interface DadosDeCobrancaForm {
  document: string;
  razaoSocial: string;
  email: string;
  /** Celular com DDD (opcional); o Asaas exige para estornar. */
  celular?: string;
  endereco: EnderecoCobrancaForm;
}

export const ENDERECO_VAZIO: EnderecoCobrancaForm = {
  cep: '',
  rua: '',
  numero: '',
  bairro: '',
  cidade: '',
  uf: '',
};

const digitos = (v: string) => String(v ?? '').replace(/\D/g, '');

/** Celular com DDD: 11 dígitos (DDD + 9 + número); aceita +55 na frente. */
export function celularValido(valor: string | null | undefined): boolean {
  let d = digitos(valor ?? '');
  if (d.startsWith('55') && d.length > 11) {
    d = d.slice(2);
  }
  return /^[1-9][0-9]9[0-9]{8}$/.test(d);
}

/** CPF (11) ou CNPJ (14) com dígito verificador. */
export function documentoValido(valor: string | null | undefined): boolean {
  const d = digitos(valor ?? '');
  if (d.length === 11) {
    return isValidCPF(d);
  }
  if (d.length === 14) {
    return isValidCNPJ(d);
  }
  return false;
}

/** O endereço só vale por inteiro: todos os campos ou nenhum. */
export function enderecoPreenchido(e: EnderecoCobrancaForm): boolean {
  return Object.values(e).some((v) => String(v ?? '').trim() !== '');
}

export function validarDadosDeCobranca(f: DadosDeCobrancaForm): string[] {
  const erros: string[] = [];
  if (!documentoValido(f.document)) {
    erros.push('Informe um CPF ou CNPJ válido.');
  }
  const email = f.email.trim();
  if (email && !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) {
    erros.push('Informe um e-mail financeiro válido.');
  }
  if (digitos(f.celular ?? '') !== '' && !celularValido(f.celular)) {
    erros.push('Informe o celular com DDD (11 dígitos).');
  }
  if (f.razaoSocial.trim().length > 120) {
    erros.push('A razão social passa de 120 caracteres.');
  }
  const e = f.endereco;
  if (enderecoPreenchido(e)) {
    const completo =
      digitos(e.cep).length === 8 &&
      e.rua.trim() &&
      e.numero.trim() &&
      e.bairro.trim() &&
      e.cidade.trim() &&
      /^[A-Za-z]{2}$/.test(e.uf.trim());
    if (!completo) {
      erros.push(
        'Endereço incompleto: informe CEP, rua, número, bairro, cidade e UF, ou deixe tudo em branco.'
      );
    }
  }
  return erros;
}

/** Argumentos da RPC tenant_atualizar_dados_cobranca. */
export function argumentosDaRpc(f: DadosDeCobrancaForm, tenantId: string) {
  return {
    p_document: digitos(f.document),
    p_razao_social: f.razaoSocial.trim() || null,
    p_email: f.email.trim() || null,
    p_endereco:
      enderecoPreenchido(f.endereco) || digitos(f.celular ?? '') !== ''
        ? {
            ...(digitos(f.celular ?? '') !== '' ? { celular: digitos(f.celular ?? '') } : {}),
            ...(enderecoPreenchido(f.endereco)
              ? {
                  cep: digitos(f.endereco.cep),
                  rua: f.endereco.rua.trim(),
                  numero: f.endereco.numero.trim(),
                  bairro: f.endereco.bairro.trim(),
                  cidade: f.endereco.cidade.trim(),
                  uf: f.endereco.uf.trim().toUpperCase(),
                }
              : {}),
          }
        : null,
    p_tenant: tenantId,
  };
}

/** Monta o formulário a partir do que está gravado em tenants (document, email, settings.cobranca). */
export function formularioDeTenant(t: {
  document?: string | null;
  email?: string | null;
  settings?: any;
}): DadosDeCobrancaForm {
  const c = t.settings?.cobranca ?? {};
  return {
    document: String(t.document ?? ''),
    razaoSocial: String(c.razao_social ?? ''),
    email: String(t.email ?? ''),
    celular: String(c.celular ?? ''),
    endereco: { ...ENDERECO_VAZIO, ...(c.endereco ?? {}) },
  };
}
