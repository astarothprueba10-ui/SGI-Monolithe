package monolithe.core_service.controller;

import lombok.RequiredArgsConstructor;
import org.springframework.dao.DataAccessException;
import org.springframework.http.*;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;
import java.time.LocalDate;

@RestController
@RequestMapping("/api/core/trabajadores")
@RequiredArgsConstructor
public class ContratoLaboralController {
 private final JdbcTemplate jdbc;
 public record Contrato(String modalidad,LocalDate fechaInicio,LocalDate fechaFin,String motivo){}
 @GetMapping("/contratos/resumen")
 @PreAuthorize("hasAuthority('hr.view')")
 public ResponseEntity<String> resumen(@AuthenticationPrincipal Jwt jwt){
  return query("fn_rrhh_contratos_resumen(?)",actor(jwt));
 }
 @GetMapping("/{id}/contratos")
 @PreAuthorize("hasAuthority('hr.view')")
 public ResponseEntity<String> historial(@PathVariable long id,@AuthenticationPrincipal Jwt jwt){
  return query("fn_rrhh_contratos_historial(?,?)",actor(jwt),id);
 }
 @PostMapping("/{id}/contratos")
 @PreAuthorize("hasAuthority('hr.edit') and hasAuthority('hr.manage_all') and hasAuthority('hr.view')")
 public ResponseEntity<String> renovar(@PathVariable long id,@RequestBody Contrato datos,@AuthenticationPrincipal Jwt jwt){
  return query("fn_rrhh_registrar_contrato(?,?,CAST(? AS text),CAST(? AS date),CAST(? AS date),CAST(? AS text))",actor(jwt),id,datos.modalidad(),datos.fechaInicio(),datos.fechaFin(),datos.motivo());
 }
 private ResponseEntity<String> query(String fn,Object...args){
  try{return ResponseEntity.ok().contentType(MediaType.APPLICATION_JSON).cacheControl(CacheControl.noStore()).body(jdbc.queryForObject("SELECT public."+fn+"::text",String.class,args));}
  catch(DataAccessException e){
   String m=e.getMostSpecificCause().getMessage();
   if(m!=null){
    if(m.contains("CONTRATO_DENEGADO"))throw new ResponseStatusException(HttpStatus.FORBIDDEN,"No tienes autorización para gestionar este contrato.");
    if(m.contains("CONTRATO_NO_ENCONTRADO"))throw new ResponseStatusException(HttpStatus.NOT_FOUND,"Trabajador no encontrado.");
    if(m.contains("CONTRATO_SOLAPADO"))throw new ResponseStatusException(HttpStatus.CONFLICT,"El nuevo periodo se superpone o es anterior a un contrato registrado.");
    if(m.contains("CONTRATO_FECHA_PASADA"))throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Las fechas del nuevo contrato no pueden ser anteriores a hoy (hora de Perú).");
    if(m.contains("CONTRATO_DATOS_INVALIDOS"))throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Revisa la modalidad, fechas, motivo y estado laboral.");
   }
   throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,"No se pudo gestionar la vigencia contractual.");
  }
 }
 private static long actor(Jwt jwt){try{long id=Long.parseLong(jwt.getSubject());if(id>0)return id;}catch(RuntimeException ignored){}throw new ResponseStatusException(HttpStatus.FORBIDDEN);}
}
