-- Ejecutar después de aplicar 298. Sin datos de trabajadores ni escrituras.
DO $$
DECLARE m integer[]:=ARRAY[240,240,240,240,240,0,0]; e integer[]:=ARRAY[480,480,480,480,480,-1,-1]; s integer[]:=ARRAY[720,720,720,720,720,-1,-1]; p integer[]:=ARRAY[0,0,0,0,0,0,0];
BEGIN
 IF NOT sgi_asesores_privado.horario_jornada_valido(m,e,s,p) THEN RAISE EXCEPTION 'Horario válido rechazado'; END IF;
 IF sgi_asesores_privado.horario_jornada_valido(ARRAY[8,240,240,240,240,0,0],e,s,p) THEN RAISE EXCEPTION 'Duración incoherente aceptada'; END IF;
 IF sgi_asesores_privado.horario_jornada_valido(m,e,ARRAY[420,720,720,720,720,-1,-1],p) THEN RAISE EXCEPTION 'Salida anterior aceptada'; END IF;
 IF sgi_asesores_privado.horario_jornada_valido(m,e,s,ARRAY[30,0,0,0,0,0,0]) THEN RAISE EXCEPTION 'Pausa incoherente aceptada'; END IF;
 IF NOT sgi_asesores_privado.horario_jornada_valido(ARRAY[210,240,240,240,240,0,0],e,s,ARRAY[30,0,0,0,0,0,0]) THEN RAISE EXCEPTION 'Pausa válida rechazada'; END IF;
 IF sgi_asesores_privado.horario_jornada_valido(m,e,s,NULL) THEN RAISE EXCEPTION 'Pausas nulas aceptadas'; END IF;
 IF sgi_asesores_privado.horario_jornada_valido(ARRAY[480,480,480,480,480,480,480],ARRAY[480,480,480,480,480,480,480],ARRAY[960,960,960,960,960,960,960],p) THEN RAISE EXCEPTION 'Exceso semanal aceptado'; END IF;
END $$;
