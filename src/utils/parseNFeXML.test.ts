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
