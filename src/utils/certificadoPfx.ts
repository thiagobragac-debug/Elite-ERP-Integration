// Lê o certificado digital A1 (.pfx / .p12) no navegador: confere a senha e extrai a validade e o titular.
// O arquivo e a senha não saem desta função (nada é enviado nem guardado aqui).

export interface DadosCertificado {
  validoDe: Date;
  validoAte: Date;
  /** Nome do titular (CN sem o CNPJ/CPF que o ICP-Brasil acrescenta depois dos dois-pontos). */
  titular: string;
  /** Só dígitos: 14 (CNPJ) ou 11 (CPF); vazio se o certificado não traz. */
  documento: string;
}

export type ResultadoPfx =
  | { ok: true; dados: DadosCertificado }
  | { ok: false; motivo: 'senha' | 'arquivo' };

export type SituacaoCertificado = 'vencido' | 'vence_em_breve' | 'valido';

export const DIAS_AVISO_CERTIFICADO = 30;

const MS_DIA = 24 * 60 * 60 * 1000;

/** Dias inteiros até o vencimento (negativo se já venceu). */
export const diasParaVencer = (validoAte: Date | string, agora: Date = new Date()): number =>
  Math.floor((new Date(validoAte).getTime() - agora.getTime()) / MS_DIA);

export const situacaoDoCertificado = (
  validoAte: Date | string,
  agora: Date = new Date()
): SituacaoCertificado => {
  const dias = diasParaVencer(validoAte, agora);
  if (dias < 0) {
    return 'vencido';
  }
  return dias <= DIAS_AVISO_CERTIFICADO ? 'vence_em_breve' : 'valido';
};

/** Separa "NOME DA EMPRESA:12345678000195" em nome e documento. */
export const separarTitular = (cn: string): { titular: string; documento: string } => {
  const [nome, ...resto] = cn.split(':');
  const digitos = resto.join(':').replace(/\D/g, '');
  const documento = digitos.length >= 14 ? digitos.slice(0, 14) : digitos.slice(0, 11);
  return {
    titular: nome.trim(),
    documento: documento.length === 14 || documento.length === 11 ? documento : '',
  };
};

export const lerCertificadoPfx = async (base64: string, senha: string): Promise<ResultadoPfx> => {
  const modulo: any = await import('node-forge');
  const forge = modulo.default ?? modulo;
  try {
    const binario = forge.util.decode64(base64);
    const p12 = forge.pkcs12.pkcs12FromAsn1(forge.asn1.fromDer(binario), senha);
    const bolsas = p12.getBags({ bagType: forge.pki.oids.certBag });
    const certs: any[] = (bolsas[forge.pki.oids.certBag] ?? [])
      .map((b: any) => b.cert)
      .filter(Boolean);
    if (certs.length === 0) {
      return { ok: false, motivo: 'arquivo' };
    }
    // O certificado do titular é o que não emitiu nenhum outro da cadeia.
    const folha =
      certs.find((c) => !certs.some((o) => o !== c && o.issuer.hash === c.subject.hash)) ??
      certs[0];
    const cn = String(folha.subject.getField('CN')?.value ?? '');
    return {
      ok: true,
      dados: {
        validoDe: folha.validity.notBefore,
        validoAte: folha.validity.notAfter,
        ...separarTitular(cn),
      },
    };
  } catch (e: any) {
    return {
      ok: false,
      motivo: /password|mac/i.test(String(e?.message ?? '')) ? 'senha' : 'arquivo',
    };
  }
};
