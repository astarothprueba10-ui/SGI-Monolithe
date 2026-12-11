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

test('regularización 08:30 AM a 05:30 PM: 8 horas diarias, 40 semanales',()=>{
 const {desde12}=require('../src/utils/horarioAsesores.ts');
 const entrada=desde12({hora:'8',minuto:'30',periodo:'AM'});
 const salida=desde12({hora:'5',minuto:'30',periodo:'PM'});
 const r=prepararCondicion({...base,entrada,salida},false,false,'1');
 assert.equal(entrada,'08:30');
 assert.equal(salida,'17:30');
 assert.deepEqual(r.payload.jornada.entradas,[510,510,510,510,510,-1,-1]);
 assert.deepEqual(r.payload.jornada.salidas,[1050,1050,1050,1050,1050,-1,-1]);
 assert.equal(r.payload.jornada.minutos.reduce((a,b)=>a+b,0),2400);
 assert.ok(prepararCondicion({...base,entrada,salida:desde12({hora:'5',minuto:'30',periodo:'AM'})},false,false,'1').error);
 assert.equal(desde12({hora:'12',minuto:'00',periodo:'AM'}),'00:00');
 assert.equal(desde12({hora:'12',minuto:'00',periodo:'PM'}),'12:00');
});

test('asesor en planilla con sueldo y comisión conserva jornada e importe',()=>{
 const r=prepararCondicion({...base,modalidad:'SUELDO_COMISION'},true,false,'1');
 assert.equal(r.payload.modalidad,'SUELDO_COMISION');
 assert.equal(r.payload.monto,'1800.00');
 assert.equal(r.payload.jornada.minutos[0],480);
 assert.ok(prepararCondicion({...base,modalidad:'SUELDO_COMISION'},true,true,'1').error);
});
