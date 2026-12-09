import { describe, expect, it } from 'vitest';
import forge from 'node-forge';
import {
  diasParaVencer,
  lerCertificadoPfx,
  separarTitular,
  situacaoDoCertificado,
} from './certificadoPfx';

// Gera um .pfx de verdade (autoassinado) com validade e senha conhecidas.
const gerarPfx = (senha: string, de: Date, ate: Date, cn: string): string => {
  const chaves = forge.pki.rsa.generateKeyPair({ bits: 1024 });
  const cert = forge.pki.createCertificate();
  cert.publicKey = chaves.publicKey;
  cert.serialNumber = '01';
  cert.validity.notBefore = de;
  cert.validity.notAfter = ate;
  const attrs = [{ name: 'commonName', value: cn }];
  cert.setSubject(attrs);
  cert.setIssuer(attrs);
  cert.sign(chaves.privateKey, forge.md.sha256.create());
  const p12 = forge.pkcs12.toPkcs12Asn1(chaves.privateKey, [cert], senha, { algorithm: '3des' });
  return forge.util.encode64(forge.asn1.toDer(p12).getBytes());
};

describe('lerCertificadoPfx', () => {
  const de = new Date('2026-01-10T12:00:00Z');
  const ate = new Date('2027-01-10T12:00:00Z');
  const pfx = gerarPfx('segredo123', de, ate, 'FAZENDA SANTA CLARA LTDA:12345678000195');

  it('devolve exatamente a validade e o titular do arquivo', async () => {
    const r = await lerCertificadoPfx(pfx, 'segredo123');
    expect(r.ok).toBe(true);
    if (r.ok) {
      expect(r.dados.validoAte.toISOString().slice(0, 10)).toBe('2027-01-10');
      expect(r.dados.validoDe.toISOString().slice(0, 10)).toBe('2026-01-10');
      expect(r.dados.titular).toBe('FAZENDA SANTA CLARA LTDA');
      expect(r.dados.documento).toBe('12345678000195');
    }
  }, 30000);

  it('recusa senha errada antes de qualquer envio', async () => {
    const r = await lerCertificadoPfx(pfx, 'senha-errada');
    expect(r).toEqual({ ok: false, motivo: 'senha' });
  });

  it('recusa arquivo que não é certificado', async () => {
    const r = await lerCertificadoPfx(forge.util.encode64('isto não é um pfx'), 'x');
    expect(r).toEqual({ ok: false, motivo: 'arquivo' });
  });
});

describe('situação do certificado', () => {
  const agora = new Date('2026-12-09T12:00:00Z');
  it('classifica vencido, perto de vencer e válido', () => {
    expect(situacaoDoCertificado('2026-12-01T00:00:00Z', agora)).toBe('vencido');
    expect(situacaoDoCertificado('2026-12-20T00:00:00Z', agora)).toBe('vence_em_breve');
    expect(situacaoDoCertificado('2027-03-01T00:00:00Z', agora)).toBe('valido');
    expect(diasParaVencer('2026-12-19T12:00:00Z', agora)).toBe(10);
  });
  it('separa nome e CNPJ/CPF do titular', () => {
    expect(separarTitular('JOAO DA SILVA:12345678901')).toEqual({
      titular: 'JOAO DA SILVA',
      documento: '12345678901',
    });
    expect(separarTitular('SO NOME')).toEqual({ titular: 'SO NOME', documento: '' });
  });
});
