#!/usr/bin/env node

import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { readdir, readFile } from 'node:fs/promises'
import { join, resolve } from 'node:path'

const repository = resolve(import.meta.dirname, '..')
const migrationDirectory = join(repository, 'services/ehr-api/database/migrations')

// These are the accepted source checksums for the immutable baseline. A
// subsequent schema change must be a new migration and deliberately extend this
// ledger; it must never rewrite an accepted migration.
const acceptedMigrations = new Map([
  ['0001_platform_and_migration_control.sql', '0658978c5f01dea74f3f4183f809e3a39198ac11484658ddb7844d1dd692f842'],
  ['0002_auth_and_canonical_identity.sql', '9c0dd720cf8f474191a2deee3889655519b9afca665c457c974b41144809ec7b'],
  ['0003_consent_and_audit.sql', '0f24ece14b73e39461798b4acc74f93433a22393c3f8d9c9dce8dc58a53e7ea4'],
  ['0004_ehr_clinical_records.sql', '8cb2222c26f1f74e959965058445b1c2584cb38d4ea8f5f4f6617c28db104d72'],
  ['0005_database_authorization.sql', 'f9431059ddcec475ae591c8c542b387dacc8a0b2191cf99ea923e0ca8ed1b2ab'],
  ['0006_phase1_authorization_vocabulary.sql', '39b78e964545bb415260f9ec43d6a12cc528d267d18d4f915c086fa4b2fbe757'],
  ['0007_least_privilege_password_upgrade.sql', '7be31ac82ed4fa34a7022649d3b9f1a5064770f299e7460045cb0e8b1c9f6794'],
  ['0008_identity_consent_integrity.sql', '8e0769ae7b889988be61f6983f24cf726faf4e2feddf1f71be267611f2babde9'],
  ['0009_document_scan_object_binding.sql', '7b6f442d87a9d2b2770bae94d393e8a618a93ae1fc61d86fe50ebdb4d11c2e33'],
  ['0010_consent_commands_and_audit_reads.sql', '8ec056d960ff75d8c9db26b55c6d953a680ce7d85f4e4b37fcf8c44d4891c8b6'],
  ['0011_governed_nin_registration.sql', '8221a54a0bf3fe8db0a22d467dfd484a7709afd9a7b0910ce8b03edecd2ead15'],
  ['0012_narrow_break_glass_authorization.sql', '8fef1dedd4c3e4b47b49353d9f5264fcf7f38746070a20effc71e716bce732e5'],
  ['0013_durable_ocr_persistence.sql', 'dcda6ef782248722ae3440f104d89fdeb747bf674b0e5347368f8c745239a20d'],
  ['0014_ocr_worker_leases.sql', 'd6d7495ef8a35750c999e38d06bfda8477c60fb2e27c95d558774a8a5f17bc7b'],
  ['0015_ocr_claim_column_resolution.sql', '718b455dfc9b9667bf82b403884e613bb08eefb145501c340d377e873822215f'],
  ['0016_governed_ocr_validation_publication.sql', 'e4bb1e57131cab2bc31a17a14d7ea5a59fc270aa3e7880c9e876810a05687d4e'],
  ['0017_lab_imported_evidence.sql', 'd16c010051c0656c5920416f463c6f877132a3b60202cc0122eec48bce35f7fb'],
  ['0018_lab_work_items.sql', '0c4323966698a8834a1c7a718fa78c5d064f40a516f8286e04229b47a9cd620e'],
  ['0019_lab_accessions_specimens.sql', 'cf2c9ba1097bda3e47b742191b6fa4c36c587f9430c4425a678a32e882ff285a'],
  ['0020_lab_test_execution_results.sql', 'f0197b82912a8d3653e3f88cddc20b18452dd6d5bab0ba64ab4bd6bedbddc932'],
  ['0021_lab_result_verification_release.sql', 'b85b587ce59aaafd7818d5ccbccdd33a874b4d68094a02dce85d1ebda8d7d5f2'],
  ['0022_lab_result_revision_kind_compatibility.sql', '03442b7281f7c56381f4fe8b817c588926da1df1da278f8f8b33defc88c77d35'],
  ['0023_pharmacy_domain_foundation.sql', 'f05f66c9d28ff571b1e88290ba39fb54c1cbf7f52ef100a801d605c5e246c654'],
  ['0024_outreach_registration_foundation.sql', '65d30c48853c39188694ce95ed0c5cb489b37ec4b5d131eb955af0b43513d5f9'],
  ['0025_identity_transactional_outbox.sql', '1a4242fb12db180bbd2cd32fb134df77c2910a7ccb10d02d17892e5bb38adc08'],
  ['0026_transactional_event_delivery.sql', '1a2c2f5269397fb54e6df5bf3ae08bf373b62f68cec3f2104994faa2d8a32f3f'],
  ['0027_super_admin_foundation.sql', '59a74a198d9b773d6a80e87b55556e569f18a47a633d6ba4107d5bb68101839f'],
  ['0028_identity_notification_migration_state.sql', 'c074a44a1e98946721de9763a230762b28aa8639b302dd57afa4edc5c92de200'],
  ['0029_governed_otp_recovery.sql', 'ac8abd701b4da141867ea3e8bf0d3d6993b6414f6dc3b43bacc25afe3728b479'],
  ['0030_patient_self_service.sql', 'c25b47c46e34b0adbe384b3964636dbe26c083d2ef3bd7d787c5e1f75fe1b9d6'],
  ['0031_emergency_notification_and_rate_limit.sql', 'f04f1cc8380dc0c6bd38d69403f23b13cad6a4e02778a0817df220da3dc3f701'],
  ['0032_governed_patient_enrollment.sql', 'c4ee4ac51ce90a622901c3f8ebd4f3ac4d72acb5a8f7addd0a2b1ea993572225'],
  ['0033_patient_record_embeddings.sql', 'a71e911253af33c92ae574da71de9bda4f8a45f27757e563d25b28abbafcd843'],
  ['0033_supabase_cutover_identity_controls.sql', '4df718e800165d27085ae4b7b79761ef2748841cb6cebe1895c3674ebc6a2bce'],
  ['0034_legacy_patient_access_secret_preservation.sql', '73cc3c6335c6366e7276b0e94c906ad668bdb9f4a627e0f78793ce2125be62ed'],
  ['0034_qoreid_verification_evidence.sql', '7dbb417aa3ff8982316606546047c37fa00559d8790e510cfd6ac622be538c18'],
  ['0035_patient_access_request_decisions.sql', '9deac031d48c5e38587cb75090ff0b1234c81dc44b5fccd0b92fd3d38d58080b'],
  ['0036_staff_access_request_visibility.sql', 'b52347897e20781add7d5db1b36851bb5892e4c5a0b268269b7a7bc3f3cb8c32'],
  ['0037_patient_notification_inbox.sql', '86a2af2c94967bb536cd004ddbb39111ab6ce2239076844e295008731b3249be'],
  ['0038_outreach_campaign_workspaces.sql', '30b0f5dfe9ca2114a956047c6165101219af57cecba6f0870c73bfad488dd28a'],
  ['0039_platform_control_settings.sql', '1eb71f69e181390014ed1bd00f2a076683c0a3f420ef945f8da111afccb3ed0b'],
  ['0040_platform_control_enforcement.sql', 'bf51abc205bc88fcb89b6318640da2448b82766050739784ab660c771259f5be'],
  ['0041_disable_initial_maintenance_mode.sql', '196d5a227cfb3aca3f87f41c629b1d4e10520a55d9961130bc92ec0112831093'],
  ['0042_outreach_campaign_membership_key.sql', 'b8cd326ea393dc80ae897822b32d0f3e8b90d6770a6e86a9207b543174a4c0d7'],
  ['0043_authoritative_product_pricing.sql', 'd892901a51540925cf54dca3c649d487c11196780460b4aa74d1442f4e8ec146'],
  ['0044_commercial_demo_requests.sql', 'a62508cd72325f2bc98a8a33530a281643a1e891740d12adab776e164fb6bf8b'],
  ['0045_outreach_campaign_registration_binding.sql', 'f5b432143ddbb9e7066313a3af221f2d4b33d85a4d7e46390e956dc5c2fff6ae'],
  ['0046_organization_onboarding.sql', '0c19d39b019e0d967160a2f0fce4f86e432be90ec7cb7da87313d1511326b2c2'],
  ['0047_provider_integration_controls.sql', '9822ce9603c21a318377abd9f9b596b17cfaa8b406bdaf5c642539cbcd79fbe4'],
  ['0048_cac_legal_entity_binding.sql', '62dbe2720db379e824be9a38b1e1648fb4c3cdb64a63904707c486c31c5f88d3'],
  ['0049_qoreid_request_quotas.sql', 'e696c52591d25531c417b6d6cccd96419758ebf5ce640de8d84562ee086d548d'],
  ['0050_patient_nin_evidence_binding.sql', 'b7354dfe7e5918e309a40f0814bce76165200a088f922e3a1d561f7d5419d59f'],
  ['0051_public_patient_enrollment.sql', '24fef483e8bd5c9cddd91b4e3ad9b6e9436c8844d44cab9d25bcb21d9a6039ec'],
  ['0052_authoritative_cac_identity.sql', '7970e20da6bbf9984d08dd36b1f7beb60b618c19d2fc1c9c970ebea49953db88'],
  ['0053_remove_unwired_piersflow_catalog.sql', '57ae02a97839c581c35a6c78c27fabdc4873000e60dfb33e8c556a39a6b58331'],
  ['0054_complete_existing_cac_evidence_binding.sql', '3c06c35ad311835a825397c5b52269a059edd426f4edb6292007cf47041d444d'],
  ['0055_verified_incomplete_cac_result.sql', 'ac451f14dee5f7e6996de89ec92172773598229515829ee90637f98ebed7a54b'],
  ['0056_cac_applicant_profile_completion.sql', '3b501b72e6c34f2d8139de077a446614666e4e37ee872721864c2f8463d52b91'],
  ['0057_legacy_nin_crosswalk_and_contact_lookup.sql', '03441563d0f429844f60ca917351f8f754375ee05c21ce4c1358849688760048'],
  ['0058_progressive_patient_nin_binding.sql', 'f7e384f1fa49c3d2a950ad08bf761644e7194a80f34ea7a622af175452608aa8'],
  ['0059_google_onboarding.sql', '2a4147ad2310c928de23c350999adea4287d84b68fee51766e6633f929052af8'],
  ['0060_patient_access_pin_profile_status.sql', '1a0b5ca25f815dcd8714cdd569e8fe336b48d8a8c53362a8e42dbe986d407f50'],
  ['0061_imported_medical_records.sql', '6a9fa6b845963521ea58c7ade0e19fb51b8ff5034de5dec42f3ded342525b7df'],
  ['0062_customer_history_access.sql', 'cabb4443cccf8cfd1c7aba76425cc135264d541b04255dd902b2c3c44adea271'],
  ['0063_notification_verified_recipient.sql', '8366e4fcaee52cb2bab10bd92b1f627c4bf67c879cec03c7b7611c4728aa90d1'],
  ['0064_standalone_platform_administration.sql', 'e15a1168835f3b227f337a3dd58f78812c7fc5e877e83a960e40b437d819cbdd'],
  ['0066_patient_chat_history.sql', 'fb1d550bdfab01d32bbf6aa6ca2f24391d742b5052bc6c0ac09c491eb587ba10'],
  ['0067_patient_chat_evidence.sql', '35b7d7893b5ae2394e1cedb67f5c44a0a05e080fcadb99723483b366a225665f'],
  ['0068_patient_attachment_extraction.sql', '5600501c91607d24a9519d78b544315cb98eec23ebfee2093700788be6353d09'],
  ['0069_patient_document_evidence.sql', '905ff6052f1569e86063d903bdf29e2400b5abf4814116b9777d5119436fbe17'],
  ['0070_staff_patient_chat.sql', '4bab7ab29ea43397975bb492775e78739c441d73fdaa70e8b5ff19fd75c123c6'],
  ['0071_standard_patient_access_runtime.sql', 'acc46753ce05759217b569ab64e0fe03643ff634473b90d8022608dd3a984d28'],
  ['0072_standard_consent_column_resolution.sql', 'ff56abd5d6a98f045ce66a8ab27b5a5981aa94d76b6d0e26af02e75556f185c7'],
  ['0073_runtime_command_repairs.sql', 'adeed7dffcb6b82d4119ef8cd2c7eef51368d977146e651e66a344134a050e48'],
  ['0074_outreach_runtime_account_lookup.sql', 'f8bb0d943f6dea1d2c2ffe1882464484067c490a256c21ad2d28e8065094dc83'],
  ['0075_patient_access_pin_actor_window.sql', '69023c99d699f01aea20f5fdeea0a0ba3d41e3da2b3f7f0efb8f92ad9f2f3c69'],
  ['0076_uniform_recovery_start_cooldown.sql', '45aa44de0b26ebe8574326d296924dff55142b41b4dc45a098c60e059a622140'],
  ['0077_fail_closed_session_guards_and_ocr_worker_leases.sql', 'b243b7a0161ea386aba2e477db9f62669571bd9440fe50321ab74f86e089bc79'],
  ['0078_platform_control_commands_repair.sql', 'a8c5ec329ef23d62765e5c35f7c8ecc5ed6c9cd44ca557614a3649385997f7d0'],
  ['0079_platform_audit_list_repair.sql', '6c1cdc0814b242935b29df684d7c44bb9bf666beaee74890d9a626a603e34d4b'],
  ['0080_fail_closed_ocr_confirmation_and_validation_guards.sql', 'f72e2f85b503a61d72ba17496f6401b12d6222f35689dad367b977f628eb633e'],
  ['0081_ocr_outbox_insert_policy.sql', '162a129d4b93b317fc3040154e7bd9e28be6e0681d48ac0915c034f1fb0dfc68'],
  ['0082_ocr_worker_queue_metrics.sql', 'ca631a4082a8978c2185d4908c31a93ea813cef76ffbd6218d15e2720708e96b'],
  ['0083_bind_patient_self_context_to_live_session.sql', '1591165d3ede78a2b4c52a221dccb08e52304ec70548245522edc5c97c9a4270'],
  ['0084_patient_emergency_contacts.sql', '4cd331440a1f15f36b109dd3b9f9fee60de43fbfd188395ae9a32f58c51b0e40'],
  ['0085_emergency_purpose_of_use.sql', '618e56311d3f74210a95accebea770d0337653563ae5c84c45d29172c1bc0969'],
  ['0086_provider_self_service_onboarding.sql', 'f810d4396b094604dab543f1eec5389a3d5ac5cc73fe561dd9a74495195b79a9'],
  ['0087_patient_grant_revocation.sql', 'f6784a554c729c1ff44a09c9085da1d0cf807b9ce0e9b1d2e7383f8a2a250320'],
  ['0088_order_route_wrong_patient.sql', '614e21d83c8bb8d059e8eeac876c7fc1dadf89e1d0031fef12779aff0e3dd193'],
  ['0089_order_route_contract_fields.sql', '191e49fd87a783caa0e1a6dddd784806a50443b20856c0c8ce55b48d7f9efe71'],
  ['0090_order_route_late_correction.sql', '78d87c950ca52fd4e91a11b08add89366565acd8a90dfbc67cbf6e076ae2eace'],
  ['0091_order_route_cannot_complete.sql', '578e6cad489d2beb544f24f1863cda1bff5b5599758af1276141047207f856a6'],
  ['0092_public_patient_signup_without_nin.sql', '01089c7a6cfbaa73f4257c8e0df53ec2aeac4d5d704b578dbc3b42e05a624174'],
  ['0093_patient_parity_identity.sql', 'f4182a94448ba53c644348dd18f1109e437bed8d5c7f61bc2e478efb7edc5d78'],
  ['0094_patient_parity_profile.sql', '478463db978c1a44f41b6bc94d4dc78e32122c9c0e773c68171e0cbca127d101'],
  ['0095_patient_sharing.sql', 'c1899057a7dadea11403b8808c7a600368a600fda46d54e4ee0a7289a272f4a0'],
  ['0096_patient_account_deletion.sql', '37d163bd8e6bc3cf9232a6c99d49560cea1bf5d0120f39cac9669ffd2ed4e135'],
  ['0097_patient_web_push.sql', 'be7145f9fe32493ed7319422bf3e76443908f00a48c97bf02e26ad5cecc530bb'],
  ['0098_sealed_demo_tenant.sql', '66bd3c23e2cdc4bf27532629ca48ddac3b25dd78bd27c5ba8b0b781d1708bab3'],
  ['0099_offline_audit_patient_allowed.sql', '1d677ad9a706c938758c140fec6fc3069f932561954d6476c5dfa615e35917a4'],
  ['0100_pharmacy_prescription_source_check.sql', '8c37599452f7432f7d2fa44c29cbf4ac8f6c7728809be28c553c2bd2f0d9927c'],
  ['0101_pharmacy_dispensing_source_check.sql', '2c10b2adfc40bb68b46a57b94036daa2a391d62ec06bebfdde3aeaa26f2d18b6'],
  ['0102_sealed_demo_story.sql', 'b32e993029270b4e76d304c90a4d696d84c6717191b73b886621062cf9798a43'],
  ['0103_platform_organization_applications.sql', '24d9ccd4dfa18aad5cf1c3d9268ff043bd001c4d5b41660b00af01c4aadfca8f'],
  ['0104_records_processing_purpose.sql', '44bd0ca33b4554071c380851726deb547f71942e660fc234d61e380041d11571'],
  ['0105_document_scanner.sql', 'bf68aaaca9e773fce6022a5241f32f35a9937cd9b496e04445b75022a43788c8'],
  ['0106_ocr_worker_account.sql', 'a78f979774aed619c656990d0f0bc531c5eb00fd4998c5b7f00337ba156414d2'],
  ['0107_ocr_page_allowance.sql', '3379f5e388f83bd1179d7fbcbe886ed57717a933e40a51f58b23116e5d46cf60'],
  ['0108_records_processing_cover_lifetime.sql', '1562c606256f18555054423b4e632bb863cf3aae6b0776bee87c30e660983ed6'],
  ['0109_support_health_id_matches.sql', '83f5928e442dba7cf2751e77255aed2d035b4d356856159dc5bb52243a10dea2'],
  ['0110_outreach_campaign_registration_lock.sql', '0a56d7fb26ea5fd78030a7ec516ec3430491fc459f2251c1e6a77fdb35ee7835'],
  ['0111_outreach_campaign_admins.sql', '971da7bed817568c6184274e59bcb9d659851149cdc70e223e94123f2ddb09d1'],
  ['0112_ocr_source_deletion_7d.sql', 'bbc494dd7db3c221ca61f9a11312e59ca2cba8e5a6759c9c3ccc65b8390d1587'],
  ['0113_records_processing_draft_publication.sql', 'af6d1df7e9e7e1761a38ac9164807e2e559394baf2db2e99672264a77808214b'],
  ['0114_collect_signup_fields.sql', '9f3e842a08a9af68a3378647474d98e738f3687c29e2d26b10ea64a5b06937e0'],
  ['0115_outreach_organisers.sql', '2ee407dfe2c6287003d15d1d8b44b1062f6968e29c2fa9930a8be67b2f2ee8a1'],
  ['0116_outreach_retention.sql', 'd590c45302484da9d3175022b30395eacd53d3618460fc3c85093a31b21d74bf'],
  ['0117_recorded_allergies.sql', '3b71fdbbe3a02071a198722ca00c0120240d5fcfd53035cd38e3a7217e53f003'],
  ['0118_outreach_screening.sql', 'b1ed2c5440a06c900cdc46d664a8e48a3b49af189a69deed2f92e513e2c274b2'],
  ['0119_outreach_health_id.sql', '2ddf1be63db7aaf3e4c9e1006570cc34f9ed5ea0e51d6f14f5ebd9ce116ef3a1'],
  ['0120_outreach_health_id_unclaimed.sql', 'aaaf65e75d00d12f4c88f4c527add6847d0c9254e636fc61f7641c3da0d1a2d5'],
  ['0121_outreach_registration_read_once.sql', 'f03a404acb315e860ccf36c1b123d64d233224be3466def963e6d322e03e43fe'],
  ['0122_patient_access_pin_day_read_write.sql', 'ad62aff87e768e45693465d8e9d3713a3645d536b10d5a8c1d620ea8cfbc8cfc'],
  ['0123_sealed_qa_tenant.sql', '72a685d7dd19152accd8f7855cf2f270893c21980d244a0697ff9c0b8da155b0'],
  ['0124_work_item_patient_cards.sql', 'd0f6e5d640f6e92cddaa12fb88b7f387e9e4f9f00c474e4ee331e5d94c71a2a1'],
  ['0125_prescription_dispensing_details.sql', '819afe2de86c400f2ad648ed928eb8318e55fdf0cd17952583b1fd1c52b25bd4'],
  ['0126_organization_staff_kinds.sql', '783f34c54d5289426f47e8c101378209f155ef499ad4e0c1290e17579190fe97'],
  ['0127_sso_relying_party.sql', '9f55a5a18e7f66ad945da200594072d34f7c3b325b852569fbc39a19e8c2687d'],
  ['0128_patient_access_pin_notice_and_named_requester.sql', 'a6680a546ba38a0df70fb6b3244672875a5d5defe6aad2af5de63f4e803805df'],
  ['0129_session_facility_selection.sql', '65705c33e1e55fd76bb06f8c19205391534c1b94b43ce890f17b82fec30ef360'],
  ['0130_desk_registration_without_nin.sql', '685a939427b1120d57a61a9c61714cda31cba9998f462253cd17801bb62220c1'],
  ['0131_own_facility_patient_access.sql', 'd57f52528357df4e647a5dc9ba69840f8f2670c46b2a1086d0be1c6dfd031021'],
  ['0132_staff_patient_search.sql', '31ff0b7bf428125950f8a3830338970b8f2dc8f0b4d23cb95509c0ae2e9fa03b'],
  ['0133_own_facility_pharmacy_and_lab_work.sql', '16e16ba7c37744e01dc8733544a6b60b03b683335568d3f5635b42b4ee37405b'],
  ['0134_sealed_qa_hospital_pharmacy_lab_staff.sql', '13a58405e179befac7eb3e1854862b33787e040177a48fa98f55557b2cedb5b7'],
  ['0135_visit_queue.sql', '8880d71e8d03ae9dea7614eb88316788d3ad16dca8974218755c8a922a6ce891'],
  ['0136_role_permission_changes.sql', '503d85cac83d368da02c0721e8c97fdd1a734ef6e4ffed0b52ef0379af2750b0'],
  ['0137_qoreid_nin_check_once.sql', 'd77983a0d82bc3c2e016f9fda0990666aecc218ac9bed6f7e9901bc90bff3543'],
  ['0138_patient_nin_link.sql', 'b11c79d4b00c31393d9887e8a73443732a8d908e1cc32a21e5abfeafce040b22'],
  ['0139_facility_staff_role_add_remove.sql', '7a90bc366628d3de24efda92487fdd56efc44f21a7d376ec61d7709c4d8baa96'],
  ['0140_session_open_patient.sql', '2b8951941ae66419b922dbbf9c6542d7b5a2207a36a8d49e6a83b47a7750a1d2'],
  ['0141_consultation_drafts.sql', '2a6b55854cce84347db47760e7691afcb60572673dc5c01756bd99431e7b32ab'],
  ['0142_vitals_entered_in_error.sql', '8260899025a85ac999a90aca78ae79d1e0c663c0bc6479fe6e011f03d5cada77'],
  ['0143_my_orders.sql', '131f9f3ecc5d97ffecf6fceb030d93ea5cda25617358581e246456b93f0ca838'],
  ['0144_pharmacy_work_item_acceptance.sql', '17f8e54c409b6a2cd8e7e4709d1a7802337c3cc4bf392081bce7ab5928192773'],
  ['0145_unknown_patient_record.sql', 'e27367ace883df85dfc4630043ffeb3e43144615b3603f187532ce2b6420bcb2'],
  ['0146_document_guard_without_ocr_schema_lookup.sql', 'b50d4250743c171709828dc59c7839c594ff729b4f64d14124c2909dbd830612'],
  ['0147_narrow_roles_for_0136_counted_staff.sql', 'f7156465b90f5781451b45e2a57f61625f50568aff3b9d8eb77936063e5c936b'],
  ['0148_prescription_changes_after_dispensing.sql', '69477c2a632aebb0df08aae14c3e5a0250cc08e375b3b8594f884466bf00657c'],
  ['0149_catalog_medicines_and_lab_tests.sql', 'a92d10f221ab1cfadc1eca18c55fc6e7ef56d79e0280fc5f0bbc29633976eac9'],
  ['0150_doctors_start_readings_again.sql', 'b8e11941ec490653cc999fb6a32a184520388b9aae65b765efead1e903ee2fd6'],
  ['0151_sealed_qa_front_desk_and_nurse_logins.sql', 'abab517679255cec2d67aadae9d44f1b629e8e3e9ee30d77cfee33817b2c75f2'],
  ['0152_catalog_diagnoses.sql', 'abfecc3571808e4ad29fdf8c1e202f65b3cdf890e9f3106b74bd6ef1bd19f9c9'],
  ['0153_clinician_recent_diagnoses.sql', '45faa6a739056cc07426fdb5363b58c7dda1dbcbc096fb6d1769ae746798500b'],
  ['0154_prescription_refills.sql', 'bb41cb74706a4767c401e00c41a200414410d0dde3d169d83028a576fa372b02'],
  // APPT-1 (Release D; Backend release H after 0154), renumbered from 0160 and 0161 at integration (#258), unsigned.
  ['0155_appointments.sql', '6da017e0f4466e09efda6cfe79bbdc626d0e42900c4fbecdf6ed5c03d4f16f0d'],
  ['0156_appointment_notices_and_call_list.sql', 'dcbaa2e3b77f541cb4277428f3e92891a3a55cbdaeaada663f058a3c610632cb'],
  // BILL-1 (Release D; Backend release I after release H), renumbered from 0162-0167 at integration (#258), unsigned.
  ['0157_billing_roles_and_codes.sql', 'def62feec68911e9d73f59ae568fe8cc6a67c26819a73f829513880ee7b5fafa'],
  ['0158_billing_settings_and_price_list.sql', 'c96e5053e752531f320406696c0f507268634cf0e317d4354bfcdef204f1c48e'],
  ['0159_bills_payments_and_hmo_cover.sql', '75d6d8a163d0bc318b9c75a0af9b5f5cb80f364bc04c6765dc208c0727f06288'],
  ['0160_till_days_and_end_of_day.sql', '7c6e1847f1c8d518d35acc4016dd8d4a723c82a92ebcb1de5c7d62782bd78d9f'],
  ['0161_pharmacy_point_of_care_stock.sql', '0796cff9382e192d7fb3cd69ccd714388fe2aec651e92d21644193590347531a'],
  ['0162_billing_and_stock_hooks.sql', '246c59e2f489d951178eb1c845f9409dead29c2c89cb4c60e955277ac420983e'],
  // ED-1 (Release D; Backend release I after Billing), renumbered from 0168 and 0169 at integration (#258), unsigned.
  ['0163_emergency_department_board.sql', '0473d7eaec5e37f3067c00ff4f22166aa5ff485040f9d42caa46af6e13845ad0'],
  ['0164_emergency_department_board_access.sql', '1db77f56a9781eec90fe047a78761220c90e7462375f5a0182becbfc9093c6db'],
  // ORD-7 facility items (lane D; Backend release J after release I), booked as 0155, renumbered at integration (#258), unsigned.
  ['0165_catalog_facility_items.sql', 'ba5d2a4606f935e16c33d6fc4e91f1a3ca39ef1b284826c2d1d1100a3ace4622'],
  ['0166_name_only_lab_tests_and_diagnoses.sql', 'e3a84bbada1661626e9662a140d2fd0fe24bce0ee8ff35c038fa59e9d0e34f4a'],
  // ORD-9's ranking fixes (lane D; release J after release I), booked as 0157 and renumbered at integration (#258), unsigned.
  ['0167_diagnosis_search_ranking.sql', 'bda4e456320a396e8229b265db68c7055c2d07097ec1ca1f8bac52f1dc2ce22c'],
  // ORD-11 order notices (lane D; Backend release J after release I and lane D's 0165-0167), booked as 0159, renumbered at integration (#258), unsigned.
  ['0168_order_notices.sql', 'bf2ef18e9eb811f135a26c2b56ef082fdeab31396b27e051b3f0b15f1d3a38bf'],
  ['0169_lab_request_groups.sql', 'f1735b496a50f9a7fd3fd6e1e6d33ddf7f6cc2895f25b4b8e23052a6cae0a871'],
  // Outreach health checks (owner decisions of 2026-12-17; the clinical lead's review "approve with changes" and
  // sign-off with one blocking condition; the DPO's approval): 0170 routine checks and 0171 sensitive test results,
  // booked as 0222 and 0223 and renumbered to follow staging's last file (0169), unsigned.
  ['0170_outreach_more_health_checks.sql', '9734bcefd1ab09dd24fe18a016502d5abde5d30fca9801c3f96d9ad27e87073f'],
  ['0171_outreach_sensitive_tests.sql', '5ba89e4f5de9555adab5ee667f7ac2ce2a311c280c3a79ddfec4cef2c58cf0a4'],
  // Admin dashboard counts (monitoring plan, owner 3 December 2026): booked as 0165, renumbered 0170 at merge with staging
  // d4879bb9 and 0172 at merge with staging 26161b42 (after the Outreach health checks' 0170-0171), unsigned.
  ['0172_admin_dashboard_counts.sql', '681dad2dfb2daf4367e58241541c88e833ce2713584751b1a9bc2a25b74a0a79'],
  // SX-6 (own password and name), numbered 0171 in release J and renumbered 0173 (#258, 17-18 December 2026) after lane D
  // 0165-0169, the Outreach health checks' 0170-0171 and #430's 0172, unsigned.
  ['0173_own_password_and_name.sql', '7a514f8472f6200af42eedbe77120c59cd273db8d362c740c39e2904100d19a0'],
  // ID-8a (merge requests and the review list), numbered 0172 in release J and renumbered 0174 (#258, 17-18 December 2026), unsigned.
  ['0174_patient_merge_requests.sql', 'f412d878123421f296850777276a45ece28199580352936741a863f722f645a7'],
  // ID-8b (a merge links two records), numbered 0173 in release J and renumbered 0175 (#258, 17-18 December 2026), unsigned.
  ['0175_patient_merge_link.sql', '235092b46a9f33202e80e14841482ad3c4ad90b748ad8a322096bc2e22acc4bb'],
  // CHW-1 (the community health worker role), numbered 0174 in release J and renumbered 0176 (#258, 17 December 2026), unsigned.
  ['0176_community_health_worker_role.sql', '10a7f128c07191db86d5237c4cde6724b8c6f40650a65ff9f844e1693773ffa9'],
  // A second approver may register a NIN case under review as a new patient, unsigned.
  ['0177_registration_second_approval.sql', '4622587938f443ebf3ed09e2536b4708da3fd7803a646bccb890fc6da79b810a'],
  // One-person lab check (owner decision 33.3), booked as 0178 and renumbered 0179 for release 6 (#258, 28 December 2026:
  // 0178 is booked for other work and comes in before this release), unsigned.
  ['0179_lab_one_person_check.sql', '6975d56a92fc255336ae3aa3714dc1f9d7b51fd1031483b75e6da5aa32b13ac9'],
  // "Discussed with the patient" (owner decisions Q24, Q28, Q31), booked as 0179 and renumbered 0180 for release 6 (#258,
  // 28 December 2026), unsigned.
  ['0180_lab_result_discussions.sql', 'e2b3cad8bfa753d6bd5a54d2a86e174b9d898726efdbafb795285bb7934652c9'],
  // Billing gap 2A (lane D, #375; owner answer 3 of 4 December 2026), booked as 0186 and renumbered 0181 for the
  // one billing release, unsigned.
  ['0181_billing_counter_default.sql', 'f617bb63f7843d055f2b35aab69a0b3b570b1033ae9b03e7e8b81ab6fad42a85'],
  // Billing 2b, the lab role's billing.bill.create (lane D), booked as 0187 and renumbered 0182, unsigned.
  ['0182_lab_bill_create.sql', '858e0187429f237d62408f100039da592b106823031bf7f5d05d94dd7a2f8af6'],
  // Billing 2c, the payer (lane D, #375; owner answer 1 of 4 December 2026), booked as 0188 and renumbered
  // 0183, unsigned.
  ['0183_billing_payer.sql', '8dbc72bb4d0f9f93ab1bd67f8b037e4b250299d594e701a1c6ae7c6419c062e5'],
  // Billing 2c, the referred-test functions (lane D, #375; owner answers 1, 2 and 6 of 4 December 2026), booked as
  // 0189 and renumbered 0184, unsigned.
  ['0184_billing_referred_tests.sql', '2c1f44a2a5968a36334b423b9406538f20f00fa3c39fcd7bb28d452c2c379663'],
  // Records patients add themselves (Akos handover step 6), first written as 0116 and booked as 0185; re-measured for
  // release 8 on 0001-0184 without 0178, unsigned.
  ['0185_patient_entries.sql', '12a5f24e57698c249b9260d67fbd019b171fd79dde92ffec5fead080134e8673'],
  // Card links (Akos handover step 8), first written as 0118 and booked as 0186 (it needs 0185; its access log is built
  // from 0175's body); re-measured for release 8, unsigned.
  ['0186_card_links.sql', '10d575db2bb2d055beb071513fb7b191d0f260e9109b08ef84c8a29bafab0997'],
  // Photos and files on those records, first written as 0117 and booked as 0187 (it needs 0185, not 0186); re-measured for
  // release 8, unsigned.
  ['0187_patient_entry_documents.sql', 'c1386f002843d18e2d79b8458b09e084110ca65acae366d4c1dbe83f10af049c'],
])

const migrationFiles = (await readdir(migrationDirectory))
  .filter((name) => /^\d{4}_.+\.sql$/.test(name))
  .sort()
assert.deepEqual(migrationFiles, [...acceptedMigrations.keys()],
  'The checked-in migration set must exactly match the reviewed ledger; add a new migration and ledger entry deliberately.')

for (const [name, expectedChecksum] of acceptedMigrations) {
  const source = await readFile(join(migrationDirectory, name))
  const actualChecksum = createHash('sha256').update(source).digest('hex')
  assert.equal(actualChecksum, expectedChecksum, `Accepted migration was modified: ${name}`)
}

const runtimeGrants = await readFile(join(repository, 'services/ehr-api/database/runtime-grants.sql'), 'utf8')
assert.match(runtimeGrants, /nobypassrls/i, 'Runtime roles must remain unable to bypass RLS')

process.stdout.write(JSON.stringify({
  status: 'passed',
  immutableMigrationCount: acceptedMigrations.size,
  acceptedMigration: [...acceptedMigrations.keys()].at(-1),
  runtimeRolesBypassRls: false,
}) + '\n')
