package monolithe.core_service.controller;
import java.time.LocalDate;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import lombok.RequiredArgsConstructor;
import monolithe.core_service.service.CommercialMfaClient;
import org.springframework.dao.DataAccessException;
import org.springframework.http.*;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

@RestController
@RequestMapping("/api/core/crm/asesores-fundamentos/incidencias")
@RequiredArgsConstructor
public class IncidenciasController {
 private final JdbcTemplate jdbc;
 private final JsonMapper mapper;
 private final CommercialMfaClient mfa;
 public record Politica(@NotNull LocalDate desde,@NotNull @Min(0) @Max(120) Integer tolerancia,@NotNull @Min(1) @Max(30) Integer plazo,@NotBlank @Size(min=20,max=500) String motivo){}
 public record PoliticaEconomica(@NotNull LocalDate desde,@NotNull @Min(0) @Max(120) Integer tolerancia,@NotNull @Min(1) @Max(30) Integer plazo,@NotNull Boolean descuentoTardanza,@NotNull @Min(0) @Max(100) Integer porcentajeTardanza,@NotBlank @Size(min=20,max=500) String motivo){}
 public record Decision(@NotNull @Positive Long idAsesor,@NotNull LocalDate fecha,@NotNull @Min(0) Integer version,@NotBlank @Pattern(regexp="SIN_AJUSTE|FALTA_INJUSTIFICADA") String decision,@NotBlank @Size(min=20,max=500) String motivo){}
 public record Solicitud(@Positive Long idAsesor,@NotNull LocalDate fecha,@NotBlank @Size(max=40) String tipo,@NotBlank @Size(min=10,max=500) String motivo){}
 public record DecisionTrabajador(@NotNull @Positive Long idTrabajador,@NotNull LocalDate fecha,@NotNull @Min(0) Integer version,@NotBlank @Pattern(regexp="SIN_AJUSTE|FALTA_INJUSTIFICADA|DESCUENTO_TARDANZA") String decision,@NotBlank @Size(min=20,max=500) String motivo){}
 public record SolicitudTrabajador(@Positive Long idTrabajador,@NotNull LocalDate fecha,@NotBlank @Size(max=40) String tipo,@NotBlank @Size(min=10,max=500) String motivo){}
 @GetMapping("/rrhh")
 @PreAuthorize("hasAuthority('advisors.labor_configure') and (hasAuthority('ROLE_RRHH') or hasAuthority('ROLE_GERENCIA'))")
 public ResponseEntity<JsonNode> listarTrabajadores(@AuthenticationPrincipal Jwt jwt,@RequestParam LocalDate desde,@RequestParam LocalDate hasta){return listaTrabajadores(jwt,desde,hasta,false);}
 @GetMapping("/rrhh/mias")
 @PreAuthorize("hasAuthority('hr.attendance_self')")
 public ResponseEntity<JsonNode> miasTrabajador(@AuthenticationPrincipal Jwt jwt,@RequestParam LocalDate desde,@RequestParam LocalDate hasta){return listaTrabajadores(jwt,desde,hasta,true);}
 private ResponseEntity<JsonNode> listaTrabajadores(Jwt jwt,LocalDate desde,LocalDate hasta,boolean propia){return sql("SELECT public.sp_rrhh_incidencias_listar_v1(?::bigint,?::date,?::date,?::boolean)::text",AsesoresFundamentosController.actor(jwt),desde,hasta,propia);}
 @PostMapping("/rrhh/solicitar")
 @PreAuthorize("hasAuthority('advisors.labor_configure') and (hasAuthority('ROLE_RRHH') or hasAuthority('ROLE_GERENCIA'))")
 public ResponseEntity<JsonNode> solicitarTrabajador(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody SolicitudTrabajador r){if(r.idTrabajador()==null)throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Seleccione trabajador.");return solicitudTrabajador(jwt,r,false);}
 @PostMapping("/rrhh/mias/solicitar")
 @PreAuthorize("hasAuthority('hr.attendance_self')")
 public ResponseEntity<JsonNode> solicitarMiaTrabajador(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody SolicitudTrabajador r){return solicitudTrabajador(jwt,r,true);}
 private ResponseEntity<JsonNode> solicitudTrabajador(Jwt jwt,SolicitudTrabajador r,boolean propia){return sql("SELECT public.sp_rrhh_incidencia_solicitar_v1(?::bigint,?::bigint,?::date,?::text,?::text,?::boolean)::text",AsesoresFundamentosController.actor(jwt),propia?null:r.idTrabajador(),r.fecha(),r.tipo(),r.motivo(),propia);}
 @PostMapping("/rrhh/decidir")
 @PreAuthorize("hasAuthority('advisors.labor_configure') and (hasAuthority('ROLE_RRHH') or hasAuthority('ROLE_GERENCIA'))")
 public ResponseEntity<JsonNode> decidirTrabajador(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody DecisionTrabajador r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){mfa.exigir(jwt,0,"ASESOR_INCIDENCIA_DECIDIR",r,token);return sql("SELECT public.sp_rrhh_incidencia_decidir_v1(?::bigint,?::bigint,?::date,?::integer,?::text,?::text)::text",AsesoresFundamentosController.actor(jwt),r.idTrabajador(),r.fecha(),r.version(),r.decision(),r.motivo());}
 @GetMapping
 @PreAuthorize("hasAuthority('advisors.labor_configure')")
 public ResponseEntity<JsonNode> listar(@AuthenticationPrincipal Jwt jwt,@RequestParam LocalDate desde,@RequestParam LocalDate hasta){return lista(jwt,desde,hasta,false);}
 @GetMapping("/mias")
 @PreAuthorize("hasAuthority('ROLE_ASESOR') and hasAuthority('advisors.attendance_self')")
 public ResponseEntity<JsonNode> mias(@AuthenticationPrincipal Jwt jwt,@RequestParam LocalDate desde,@RequestParam LocalDate hasta){return lista(jwt,desde,hasta,true);}
 private ResponseEntity<JsonNode> lista(Jwt jwt,LocalDate desde,LocalDate hasta,boolean propia){return sql("SELECT public.sp_asesores_incidencias_listar_v1(?::bigint,?::date,?::date,?::boolean)::text",AsesoresFundamentosController.actor(jwt),desde,hasta,propia);}
 @PostMapping("/politica")
 @PreAuthorize("hasAuthority('ROLE_GERENCIA') and hasAuthority('advisors.commercial_configure')")
 public ResponseEntity<JsonNode> politica(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody Politica r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){mfa.exigir(jwt,0,"ASESOR_INCIDENCIA_POLITICA",r,token);return sql("SELECT public.sp_asesores_incidencia_politica_v1(?::bigint,?::date,?::integer,?::integer,?::text)::text",AsesoresFundamentosController.actor(jwt),r.desde(),r.tolerancia(),r.plazo(),r.motivo());}
 @PostMapping("/politica/economica")
 @PreAuthorize("hasAuthority('ROLE_GERENCIA') and hasAuthority('advisors.commercial_configure')")
 public ResponseEntity<JsonNode> politicaEconomica(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody PoliticaEconomica r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){mfa.exigir(jwt,0,"ASESOR_INCIDENCIA_POLITICA",r,token);return sql("SELECT public.sp_rrhh_politica_tardanza_v1(?::bigint,?::date,?::integer,?::integer,?::boolean,?::integer,?::text)::text",AsesoresFundamentosController.actor(jwt),r.desde(),r.tolerancia(),r.plazo(),r.descuentoTardanza(),r.porcentajeTardanza(),r.motivo());}
 @PostMapping("/solicitar")
 @PreAuthorize("hasAuthority('advisors.labor_configure')")
 public ResponseEntity<JsonNode> solicitar(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody Solicitud r){if(r.idAsesor()==null)throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Seleccione asesor.");return solicitud(jwt,r,false);}
 @PostMapping("/mias/solicitar")
 @PreAuthorize("hasAuthority('ROLE_ASESOR') and hasAuthority('advisors.attendance_self')")
 public ResponseEntity<JsonNode> solicitarMia(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody Solicitud r){return solicitud(jwt,r,true);}
 private ResponseEntity<JsonNode> solicitud(Jwt jwt,Solicitud r,boolean propia){return sql("SELECT public.sp_asesores_incidencia_solicitar_v1(?::bigint,?::bigint,?::date,?::text,?::text,?::boolean)::text",AsesoresFundamentosController.actor(jwt),propia?null:r.idAsesor(),r.fecha(),r.tipo(),r.motivo(),propia);}
 @PostMapping("/decidir")
 @PreAuthorize("hasAuthority('advisors.labor_configure')")
 public ResponseEntity<JsonNode> decidir(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody Decision r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){mfa.exigir(jwt,0,"ASESOR_INCIDENCIA_DECIDIR",r,token);return sql("SELECT public.sp_asesores_incidencia_decidir_v1(?::bigint,?::bigint,?::date,?::integer,?::text,?::text)::text",AsesoresFundamentosController.actor(jwt),r.idAsesor(),r.fecha(),r.version(),r.decision(),r.motivo());}
 private ResponseEntity<JsonNode> sql(String q,Object... args){try{return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(mapper.readTree(jdbc.queryForObject(q,String.class,args)));}catch(DataAccessException e){String s=e.getMostSpecificCause().getMessage();if(s!=null){for(String k:new String[]{"ASESOR_INVALIDO","ASESOR_CONFLICTO","ASESOR_DENEGADO"}){int i=s.indexOf(k+"|");if(i>=0){String m=s.substring(i+k.length()+1).split("\\r?\\n",2)[0];throw new ResponseStatusException(k.equals("ASESOR_DENEGADO")?HttpStatus.FORBIDDEN:k.equals("ASESOR_CONFLICTO")?HttpStatus.CONFLICT:HttpStatus.BAD_REQUEST,m);}}}throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,"No fue posible consultar o registrar la incidencia.");}}
}
