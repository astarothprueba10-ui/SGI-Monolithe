package monolithe.core_service.controller;

import jakarta.validation.Valid;
import java.util.UUID;
import monolithe.core_service.dto.FlujoPrepagoRequests.*;
import monolithe.core_service.dto.EnlaceCargaVoucherCuotaResponse;
import monolithe.core_service.service.financiamiento.FlujoPrepagoService;
import org.springframework.http.*;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.databind.JsonNode;

@RestController
@RequestMapping("/api/core")
public class FlujoPrepagoController {
 private final FlujoPrepagoService service;
 public FlujoPrepagoController(FlujoPrepagoService service){this.service=service;}
 @GetMapping("/portal-cliente/prepagos/flujo/{idVenta}")
 @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
 public ResponseEntity<JsonNode> estado(@AuthenticationPrincipal Jwt jwt,@PathVariable long idVenta){return respuesta(service.estado(actor(jwt),idVenta));}
 @PostMapping("/portal-cliente/prepagos/flujo/cotizar")
 @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
 public ResponseEntity<JsonNode> cotizar(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody Cotizar r){return respuesta(service.cotizar(actor(jwt),r));}
 @PostMapping("/portal-cliente/prepagos/flujo/conformar")
 @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
 public ResponseEntity<JsonNode> conformar(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody Conformar r){return respuesta(service.conformar(actor(jwt),r));}
 @PostMapping("/portal-cliente/prepagos/flujo/cancelar")
 @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
 public ResponseEntity<JsonNode> cancelar(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody Cancelar r){return respuesta(service.cancelar(actor(jwt),r));}
 @PostMapping("/portal-cliente/prepagos/flujo/preparar")
 @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
 public ResponseEntity<EnlaceCargaVoucherCuotaResponse> preparar(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody Preparar r){return respuesta(service.preparar(actor(jwt),r));}
 @PostMapping("/portal-cliente/prepagos/flujo/registrar")
 @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
 public ResponseEntity<JsonNode> registrar(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody Registrar r){return respuesta(service.registrar(actor(jwt),r));}
 @GetMapping("/finanzas/prepagos/flujo/{idCarga}/archivo")
 @PreAuthorize("hasAuthority('finance.view')")
 public ResponseEntity<FlujoPrepagoService.Archivo> archivo(@AuthenticationPrincipal Jwt jwt,@PathVariable UUID idCarga){return respuesta(service.archivo(actor(jwt),idCarga));}
 @PostMapping("/finanzas/prepagos/flujo/revisar")
 @PreAuthorize("hasAuthority('finance.view') and hasAuthority('finance.edit')")
 public ResponseEntity<JsonNode> revisar(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody Revisar r){return respuesta(service.revisar(actor(jwt),r));}
 private static <T> ResponseEntity<T> respuesta(T value){return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(value);}
 private static long actor(Jwt jwt){
  try{long id=Long.parseLong(jwt==null?null:jwt.getSubject());if(id<=0)throw new NumberFormatException();return id;}
  catch(NumberFormatException e){throw new ResponseStatusException(HttpStatus.UNAUTHORIZED,"Sesión inválida.");}
 }
}
