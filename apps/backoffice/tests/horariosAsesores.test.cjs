const test=require('node:test');
const assert=require('node:assert/strict');
const {aMin,aHora,a12,desde12,mostrarHora,errorHorario,horarioInicial,semanaInicial,aplicarBase,resumenSemana}=require('../src/utils/horarioAsesores.ts');
const base={entrada:'08:30',salida:'17:30',pausa:'60'};
test('AM/PM explícito: conversión bidireccional de los 1440 minutos del día',()=>{
 for(let i=0;i<1440;i++){assert.equal(aMin(desde12(a12(aHora(i)))),i);}
 assert.equal(desde12({hora:'12',minuto:'00',periodo:'AM'}),'00:00');
 assert.equal(desde12({hora:'12',minuto:'00',periodo:'PM'}),'12:00');
 assert.equal(desde12({hora:'5',minuto:'30',periodo:'PM'}),'17:30');
 assert.equal(mostrarHora(1050),'05:30 PM');
 for(const bad of [{hora:'',minuto:'30',periodo:'PM'},{hora:'13',minuto:'00',periodo:'PM'},{hora:'5',minuto:'60',periodo:'PM'},{hora:'5',minuto:'30',periodo:'XX'}])assert.equal(desde12(bad),'');
});
test('08:30 AM a 05:30 PM, 60 min de refrigerio, lunes a sábado: 48 horas',()=>{
 const days=semanaInicial().map((d,i)=>({...d,activo:i<6}));
 const r=resumenSemana(aplicarBase(days,base));
 assert.deepEqual(r.minutos,[480,480,480,480,480,480,0]);
 assert.equal(r.total,2880);assert.equal(r.error,null);
});
test('las modificaciones del horario base se propagan sin sobrescribir las excepciones',()=>{
 const days=semanaInicial();
 days[2]={activo:true,personalizado:true,entrada:'09:00',salida:'13:00',pausa:'0'};
 const updated=aplicarBase(days,base);
 assert.equal(updated[2].entrada,'09:00');assert.equal(updated[1].entrada,'08:30');
 assert.equal(resumenSemana(updated).total,2160);
 assert.equal(resumenSemana(aplicarBase(updated.map((d,i)=>i===2?{...d,personalizado:false}:d),base)).total,2400);
});
test('se conserva el horario existente, descansos y excepciones al abrir personalización',()=>{
 const j={minutos:[480,480,240,480,480,0,0],entradas:[510,510,540,510,510,-1,-1],salidas:[1050,1050,780,1050,1050,-1,-1],pausas:[60,60,0,60,60,0,0]};
 assert.deepEqual(horarioInicial(j),base);
 const d=semanaInicial(j);
 assert.equal(d[2].personalizado,true);assert.equal(d[5].activo,false);
 assert.deepEqual(resumenSemana(aplicarBase(d,base)).minutos,j.minutos);
});
test('rechaza vacíos, hora anterior, medianoche cruzada, descanso inválido y límites',()=>{
 for(const b of [{...base,entrada:''},{...base,salida:'05:30'},{...base,entrada:'20:00',salida:'01:00'},{...base,salida:'08:30'},{...base,pausa:''},{...base,pausa:'-1'},{...base,pausa:'2.5'},{...base,pausa:'540'},{...base,pausa:'720'},{entrada:'00:00',salida:'13:00',pausa:'0'}])assert.ok(errorHorario(b),JSON.stringify(b));
 assert.ok(resumenSemana(semanaInicial()).incompletos);
 assert.ok(resumenSemana(aplicarBase(semanaInicial().map(d=>({...d,activo:true})),base)).error);
 assert.ok(resumenSemana(semanaInicial().map(d=>({...d,activo:false}))).error);
 assert.equal(errorHorario({entrada:'00:00',salida:'12:00',pausa:'0'}),null);
 assert.equal(errorHorario({entrada:'08:00',salida:'08:01',pausa:'0'}),null);
});

test('recupera horario global por modalidad y protege referencias individuales o antiguas',()=>{
 const {jornadaReferencia,referenciasGlobales}=require('../src/utils/horarioAsesores.ts');
 const j={id:1,desde:'2026-12-01',idCondicion:3,origen:'GLOBAL',divisor:30,minutos:[480,480,480,480,480,0,0],entradas:[510,510,510,510,510,-1,-1],salidas:[1050,1050,1050,1050,1050,-1,-1],pausas:[60,60,60,60,60,0,0]};
 const individual={...j,id:2,desde:'2026-12-05',origen:'INDIVIDUAL'};
 const otro={...j,id:3,idCondicion:4,divisor:25};
 const a={idCondicion:3,horario:'Completo',jornadas:[individual,j]};
 const b={idCondicion:4,horario:'Medio',jornadas:[otro]};
 assert.equal(jornadaReferencia(a).id,2);
 assert.equal(jornadaReferencia({...a,idCondicion:99}),undefined);
 assert.deepEqual(referenciasGlobales([a,b],'Completo','2026-12-09').map(j=>j.id),[1]);
 assert.deepEqual(referenciasGlobales([a,b],'Medio','2026-12-09').map(j=>j.id),[3]);
 assert.equal(referenciasGlobales([a,b],'','2026-12-09').length,2);
 assert.equal(referenciasGlobales([a,{...a,jornadas:[{...j,id:4}]}],'','2026-12-09').length,1);
 assert.equal(referenciasGlobales([a],'','2026-11-30')[0].id,1); // próxima jornada ya guardada
});


test('Horarios y asistencia exige Gerencia o RRHH y permiso laboral',()=>{
 const {puedeGestionarHorarios}=require('../src/utils/asistenciaNavigation.ts');
 for(const rol of ['Gerencia','RRHH']){assert.equal(puedeGestionarHorarios([rol],true),true);assert.equal(puedeGestionarHorarios([rol],false),false);}
 for(const rol of ['Administrador','Finanzas','Asesor','Marketing','Supervisor comercial'])assert.equal(puedeGestionarHorarios([rol],true),false);
 assert.equal(puedeGestionarHorarios(['Asesor','RRHH'],true),true);
});
