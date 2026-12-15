import { describe, expect, it } from 'vitest';
import { parseNFeXML } from './parseNFeXML';

const xml = (imposto: string) => `<?xml version="1.0" encoding="UTF-8"?>
<nfeProc xmlns="http://www.portalfiscal.inf.br/nfe" versao="4.00"><NFe><infNFe Id="NFe35261212345678000195550010000012341000012349" versao="4.00">
<ide><cUF>35</cUF><mod>55</mod><serie>1</serie><nNF>1234</nNF><dhEmi>2026-12-05T10:30:00-03:00</dhEmi></ide>
<emit><CNPJ>12345678000195</CNPJ><xNome>FORN</xNome></emit>
<dest><CNPJ>98765432000110</CNPJ><xNome>DEST</xNome></dest>
<det nItem="1"><prod><cProd>A</cProd><xProd>MILHO</xProd><NCM>10059010</NCM><CFOP>1102</CFOP><uCom>SC</uCom><qCom>10</qCom><vUnCom>100</vUnCom><vProd>1000.00</vProd></prod>${imposto}</det>
<total><ICMSTot><vProd>1000.00</vProd><vNF>1000.00</vNF></ICMSTot></total></infNFe></NFe></nfeProc>`;

describe('parseNFeXML - grupo IBSCBS por item', () => {
  it('lê CST, classificação, base, alíquotas e valores por ente', () => {
    const r = parseNFeXML(
      xml(`<imposto><IBSCBS><CST>000</CST><cClassTrib>000001</cClassTrib><gIBSCBS><vBC>1000.00</vBC>
<gIBSUF><pIBSUF>0.10</pIBSUF><vIBSUF>1.00</vIBSUF></gIBSUF><gIBSMun><pIBSMun>0.00</pIBSMun><vIBSMun>0.00</vIBSMun></gIBSMun>
<gCBS><pCBS>0.90</pCBS><vCBS>9.00</vCBS></gCBS></gIBSCBS></IBSCBS></imposto>`)
    );
    const i = r.itens[0].impostos?.ibsCbs;
    expect(i).toMatchObject({
      CST: '000',
      cClassTrib: '000001',
      vBC: 1000,
      pIBSUF: 0.1,
      vIBSUF: 1,
      pCBS: 0.9,
      vCBS: 9,
    });
  });

  it('item sem o grupo novo não ganha ibsCbs', () => {
    const r = parseNFeXML(
      xml(`<imposto><ICMS><ICMS00><vICMS>120.00</vICMS></ICMS00></ICMS></imposto>`)
    );
    expect(r.itens[0].impostos?.ibsCbs).toBeUndefined();
    expect(r.itens[0].impostos?.vICMS).toBe(120);
  });
});

describe('parseNFeXML - PCT-25 (COM-06/COM-16)', () => {
  const base = (extra: { prod?: string; total?: string; ide?: string; prot?: string }) =>
    `<?xml version="1.0" encoding="UTF-8"?>
<nfeProc xmlns="http://www.portalfiscal.inf.br/nfe" versao="4.00"><NFe><infNFe Id="NFe35261212345678000195550010000012341000012349" versao="4.00">
<ide><mod>55</mod><serie>1</serie><nNF>9</nNF><dhEmi>2026-12-05T10:30:00-03:00</dhEmi>${extra.ide || ''}</ide>
<emit><CNPJ>12345678000195</CNPJ><xNome>FORN</xNome></emit>
<det nItem="1"><prod><cProd>V</cProd><xProd>VACINA</xProd><uCom>FR</uCom><qCom>100</qCom><vUnCom>2</vUnCom><vProd>200.00</vProd>${extra.prod || ''}</prod></det>
<total><ICMSTot><vProd>200.00</vProd>${extra.total || ''}<vNF>200.00</vNF></ICMSTot></total></infNFe></NFe>${extra.prot || ''}</nfeProc>`;

  it('lê seguro, finalidade, tipo de operação e protocolo', () => {
    const r = parseNFeXML(
      base({
        total: '<vSeg>10.00</vSeg>',
        ide: '<tpNF>0</tpNF><finNFe>4</finNFe>',
        prot: '<protNFe><infProt><cStat>100</cStat></infProt></protNFe>',
      })
    );
    expect(r.vSeg).toBe(10);
    expect(r.finNFe).toBe('4');
    expect(r.tpNF).toBe('0');
    expect(r.cStat).toBe('100');
  });

  it('um <rastro> preenche lote e validade do item', () => {
    const r = parseNFeXML(
      base({ prod: '<rastro><nLote>L1</nLote><qLote>100</qLote><dVal>2027-06-30</dVal></rastro>' })
    );
    expect(r.itens).toHaveLength(1);
    expect(r.itens[0]).toMatchObject({ lote: 'L1', validade: '2027-06-30', uCom: 'FR', qCom: 100 });
  });

  it('vários <rastro> dividem o item em linhas por lote', () => {
    const r = parseNFeXML(
      base({
        prod:
          '<rastro><nLote>A</nLote><qLote>60</qLote><dVal>2027-01-31</dVal></rastro>' +
          '<rastro><nLote>B</nLote><qLote>40</qLote><dVal>2027-02-28</dVal></rastro>',
      })
    );
    expect(r.itens.map((i) => [i.lote, i.qCom, i.vProd])).toEqual([
      ['A', 60, 120],
      ['B', 40, 80],
    ]);
  });
});

describe('chaveNFeValida / decodificarXml', () => {
  it('confere 44 dígitos e o dígito verificador', async () => {
    const { chaveNFeValida } = await import('./parseNFeXML');
    const corpo = '3526121234567800019555001000001234100001234';
    let soma = 0;
    let peso = 2;
    for (let k = corpo.length - 1; k >= 0; k--) {
      soma += Number(corpo[k]) * peso;
      peso = peso === 9 ? 2 : peso + 1;
    }
    const r = soma % 11;
    const dv = r < 2 ? 0 : 11 - r;
    expect(chaveNFeValida(corpo + dv)).toBe(true);
    expect(chaveNFeValida(corpo + ((dv + 1) % 10))).toBe(false);
    expect(chaveNFeValida('123')).toBe(false);
  });

  it('decodifica Windows-1252 declarado no prólogo', async () => {
    const { decodificarXml } = await import('./parseNFeXML');
    const bytes = new Uint8Array([
      ...new TextEncoder().encode('<?xml version="1.0" encoding="windows-1252"?><a>'),
      0xe7,
      0xe3,
      ...new TextEncoder().encode('o</a>'),
    ]);
    expect(decodificarXml(bytes.buffer)).toContain('ção');
  });
});
