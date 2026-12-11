const test=require('node:test');
const assert=require('node:assert/strict');
const {condicionInicial,prepararCondicion}=require('../src/components/Workers/workerCompensationPolicy.ts');
const base={...condicionInicial(),monto:'1800.00',entrada:'08:00',salida:'17:00',pausa:'60'};
test('alta fija reutiliza el horario y exige monto y modalidad',()=>{
 const r=prepararCondicion(base,false,false,'1');
 assert.equal(r.payload.modalidad,'SUELDO_FIJO');
 assert.deepEqual(r.payload.jornada.minutos,[480,480,480,480,480,0,0]);
 assert.ok(prepararCondicion(base,false,false,'').error);
 assert.ok(prepararCondicion({...base,monto:'0'},false,false,'1').error);
 assert.ok(prepararCondicion(base,true,false,'1').error);
});
test('comisionista independiente no genera sueldo o jornada',()=>{
 const r=prepararCondicion({...base,modalidad:'SOLO_COMISION'},true,true,'1');
 assert.deepEqual(r.payload,{modalidad:'SOLO_COMISION',monto:0,jornada:null});
 assert.ok(prepararCondicion({...base,modalidad:'SOLO_COMISION'},true,false,'1').error);
});
test('honorarios y errores de jornada',()=>{
 assert.equal(prepararCondicion(base,false,true,'').payload.jornada,null);
 assert.ok(prepararCondicion({...base,dias:Array(7).fill(true)},false,false,'1').error);
 assert.ok(prepararCondicion({...base,salida:'07:00'},false,false,'1').error);
});
