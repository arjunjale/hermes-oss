// Made by hand from public knowledge: code, latitude, longitude, city|airport, by time zone and country.
// Checked against Apple Maps and the time zone database.

/// The airports people fly to most. These come first when searching.
let mainAirports = """
# America/Los_Angeles US
SFO 37.619 -122.375 San Francisco;OAK 37.721 -122.221 Oakland;SJC 37.363 -121.929 San Jose, California;SMF 38.695 -121.591 Sacramento;LAX 33.943 -118.408 Los Angeles;BUR 34.201 -118.359 Burbank;SNA 33.676 -117.868 Santa Ana;ONT 34.056 -117.601 Ontario, California;LGB 33.818 -118.152 Long Beach;SAN 32.734 -117.190 San Diego;PSP 33.830 -116.507 Palm Springs;SBA 34.426 -119.840 Santa Barbara;MRY 36.587 -121.843 Monterey;FAT 36.776 -119.718 Fresno;SEA 47.449 -122.309 Seattle;PDX 45.589 -122.598 Portland, Oregon;GEG 47.620 -117.534 Spokane;LAS 36.080 -115.152 Las Vegas;RNO 39.499 -119.768 Reno
# America/Vancouver CA
YVR 49.194 -123.184 Vancouver;YYJ 48.647 -123.426 Victoria;YLW 49.956 -119.378 Kelowna
# America/Phoenix US
PHX 33.434 -112.012 Phoenix;TUS 32.116 -110.941 Tucson;FLG 35.140 -111.669 Flagstaff
# America/Denver US
DEN 39.862 -104.673 Denver;COS 38.806 -104.701 Colorado Springs;ASE 39.223 -106.869 Aspen;SLC 40.788 -111.978 Salt Lake City;ABQ 35.040 -106.609 Albuquerque;SAF 35.617 -106.089 Santa Fe;ELP 31.807 -106.378 El Paso;JAC 43.607 -110.738 Jackson Hole;BZN 45.777 -111.153 Bozeman;FCA 48.311 -114.256 Kalispell
# America/Boise US
BOI 43.564 -116.223 Boise
# America/Edmonton CA
YYC 51.114 -114.020 Calgary;YEG 53.310 -113.580 Edmonton
# America/Chicago US
ORD 41.979 -87.905 Chicago|O'Hare;MDW 41.786 -87.752 Chicago|Midway;DFW 32.897 -97.038 Dallas|Fort Worth;DAL 32.847 -96.852 Dallas|Love Field;IAH 29.984 -95.341 Houston|Bush;HOU 29.645 -95.279 Houston|Hobby;AUS 30.195 -97.670 Austin;SAT 29.534 -98.470 San Antonio;MSP 44.882 -93.222 Minneapolis;MSY 29.993 -90.258 New Orleans;BNA 36.125 -86.678 Nashville;MEM 35.042 -89.977 Memphis;STL 38.749 -90.370 St. Louis;MCI 39.298 -94.714 Kansas City;MKE 42.947 -87.897 Milwaukee;OMA 41.303 -95.894 Omaha;OKC 35.393 -97.601 Oklahoma City;TUL 36.198 -95.888 Tulsa;BHM 33.563 -86.754 Birmingham, Alabama;HSV 34.637 -86.775 Huntsville;DSM 41.534 -93.663 Des Moines;MSN 43.140 -89.338 Madison
# America/Winnipeg CA
YWG 49.910 -97.240 Winnipeg
# America/New_York US
JFK 40.640 -73.779 New York|Kennedy;LGA 40.777 -73.873 New York|LaGuardia;EWR 40.693 -74.169 Newark;BOS 42.363 -71.006 Boston;PHL 39.872 -75.241 Philadelphia;PIT 40.491 -80.233 Pittsburgh;BWI 39.175 -76.668 Baltimore;DCA 38.852 -77.038 Washington|Reagan;IAD 38.945 -77.456 Washington|Dulles;ATL 33.637 -84.428 Atlanta;MIA 25.793 -80.291 Miami;FLL 26.073 -80.153 Fort Lauderdale;PBI 26.683 -80.096 West Palm Beach;MCO 28.429 -81.309 Orlando;TPA 27.976 -82.533 Tampa;RSW 26.536 -81.755 Fort Myers;JAX 30.494 -81.688 Jacksonville;SAV 32.128 -81.202 Savannah;CHS 32.899 -80.041 Charleston;CLT 35.214 -80.943 Charlotte;RDU 35.878 -78.787 Raleigh;RIC 37.505 -77.320 Richmond;ORF 36.895 -76.201 Norfolk;CLE 41.412 -81.850 Cleveland;CMH 39.998 -82.892 Columbus;CVG 39.049 -84.668 Cincinnati;BUF 42.940 -78.732 Buffalo;ROC 43.119 -77.672 Rochester;SYR 43.111 -76.106 Syracuse;ALB 42.748 -73.803 Albany;BDL 41.939 -72.683 Hartford;PVD 41.724 -71.428 Providence;PWM 43.646 -70.309 Portland, Maine;BTV 44.472 -73.153 Burlington;MHT 42.933 -71.436 Manchester, New Hampshire;HPN 41.067 -73.708 White Plains;EYW 24.556 -81.760 Key West
# America/Detroit US
DTW 42.212 -83.353 Detroit;GRR 42.881 -85.523 Grand Rapids
# America/Indiana/Indianapolis US
IND 39.717 -86.294 Indianapolis
# America/Kentucky/Louisville US
SDF 38.174 -85.736 Louisville
# America/Toronto CA
YYZ 43.677 -79.631 Toronto|Pearson;YTZ 43.627 -79.396 Toronto|Billy Bishop;YOW 45.323 -75.669 Ottawa;YUL 45.471 -73.741 Montreal;YQB 46.791 -71.393 Quebec City
# America/Halifax CA
YHZ 44.881 -63.509 Halifax
# America/St_Johns CA
YYT 47.619 -52.752 St. John's
# America/Anchorage US
ANC 61.174 -149.996 Anchorage;FAI 64.815 -147.856 Fairbanks
# America/Juneau US
JNU 58.355 -134.576 Juneau
# Pacific/Honolulu US
HNL 21.319 -157.922 Honolulu;OGG 20.899 -156.430 Maui;KOA 19.739 -156.046 Kona;LIH 21.976 -159.339 Kauai;ITO 19.720 -155.048 Hilo
# America/Mexico_City MX
MEX 19.436 -99.072 Mexico City;NLU 19.757 -99.015 Mexico City|Felipe Ángeles;GDL 20.522 -103.311 Guadalajara;OAX 17.000 -96.727 Oaxaca
# America/Monterrey MX
MTY 25.778 -100.107 Monterrey
# America/Merida MX
MID 20.937 -89.658 Mérida
# America/Cancun MX
CUN 21.037 -86.877 Cancún;CZM 20.522 -86.926 Cozumel;TQO 20.166 -87.655 Tulum
# America/Bahia_Banderas MX
PVR 20.680 -105.254 Puerto Vallarta
# America/Mazatlan MX
SJD 23.152 -109.721 Los Cabos;MZT 23.161 -106.266 Mazatlán
# America/Tijuana MX
TIJ 32.541 -116.970 Tijuana
# America/Puerto_Rico PR
SJU 18.439 -66.002 San Juan
# America/St_Thomas VI
STT 18.337 -64.973 St. Thomas;STX 17.702 -64.799 St. Croix
# America/Nassau BS
NAS 25.039 -77.466 Nassau
# America/Jamaica JM
MBJ 18.504 -77.913 Montego Bay;KIN 17.936 -76.788 Kingston
# America/Santo_Domingo DO
PUJ 18.567 -68.363 Punta Cana;SDQ 18.430 -69.669 Santo Domingo
# America/Aruba AW
AUA 12.501 -70.015 Aruba
# America/Curacao CW
CUR 12.189 -68.960 Curaçao
# America/Barbados BB
BGI 13.075 -59.492 Barbados
# America/Lower_Princes SX
SXM 18.041 -63.109 St. Maarten
# America/Grand_Turk TC
PLS 21.774 -72.266 Turks and Caicos
# America/Cayman KY
GCM 19.293 -81.358 Grand Cayman
# America/Havana CU
HAV 22.989 -82.409 Havana
# Atlantic/Bermuda BM
BDA 32.364 -64.679 Bermuda
# America/Costa_Rica CR
SJO 9.994 -84.209 San José, Costa Rica;LIR 10.593 -85.544 Liberia, Costa Rica
# America/Guatemala GT
GUA 14.583 -90.527 Guatemala City
# America/El_Salvador SV
SAL 13.441 -89.056 San Salvador
# America/Belize BZ
BZE 17.539 -88.308 Belize City
# America/Panama PA
PTY 9.071 -79.383 Panama City
# America/Bogota CO
BOG 4.702 -74.147 Bogotá;MDE 6.165 -75.423 Medellín;CTG 10.442 -75.513 Cartagena
# America/Guayaquil EC
UIO -0.129 -78.358 Quito;GYE -2.157 -79.884 Guayaquil
# America/Lima PE
LIM -12.022 -77.114 Lima;CUZ -13.536 -71.939 Cusco
# America/Santiago CL
SCL -33.393 -70.786 Santiago
# America/Argentina/Buenos_Aires AR
EZE -34.822 -58.536 Buenos Aires|Ezeiza;AEP -34.559 -58.416 Buenos Aires|Aeroparque
# America/Montevideo UY
MVD -34.838 -56.031 Montevideo
# America/Sao_Paulo BR
GRU -23.436 -46.473 São Paulo|Guarulhos;CGH -23.626 -46.656 São Paulo|Congonhas;GIG -22.810 -43.251 Rio de Janeiro|Galeão;SDU -22.910 -43.163 Rio de Janeiro|Santos Dumont;BSB -15.871 -47.919 Brasília;FLN -27.670 -48.553 Florianópolis;IGU -25.600 -54.485 Foz do Iguaçu
# America/Bahia BR
SSA -12.909 -38.322 Salvador
# America/Recife BR
REC -8.126 -34.923 Recife
# Atlantic/Reykjavik IS
KEF 63.985 -22.606 Reykjavík|Keflavík
# Europe/London GB
LHR 51.471 -0.461 London|Heathrow;LGW 51.148 -0.190 London|Gatwick;STN 51.885 0.235 London|Stansted;LTN 51.875 -0.368 London|Luton;LCY 51.505 0.055 London|City;MAN 53.354 -2.275 Manchester;EDI 55.950 -3.373 Edinburgh;GLA 55.872 -4.433 Glasgow;BHX 52.454 -1.748 Birmingham;BRS 51.383 -2.719 Bristol;NCL 55.038 -1.692 Newcastle;LPL 53.334 -2.850 Liverpool;BFS 54.658 -6.216 Belfast;INV 57.543 -4.048 Inverness
# Europe/Dublin IE
DUB 53.421 -6.270 Dublin;ORK 51.841 -8.491 Cork;SNN 52.702 -8.925 Shannon
# Europe/Lisbon PT
LIS 38.781 -9.136 Lisbon;OPO 41.248 -8.681 Porto;FAO 37.014 -7.966 Faro
# Atlantic/Madeira PT
FNC 32.698 -16.774 Madeira
# Atlantic/Azores PT
PDL 37.741 -25.698 Ponta Delgada
# Europe/Madrid ES
MAD 40.472 -3.561 Madrid;BCN 41.297 2.078 Barcelona;AGP 36.675 -4.499 Málaga;SVQ 37.418 -5.893 Seville;VLC 39.489 -0.482 Valencia;BIO 43.301 -2.911 Bilbao;ALC 38.282 -0.558 Alicante;PMI 39.552 2.739 Palma de Mallorca;IBZ 38.873 1.373 Ibiza
# Atlantic/Canary ES
TFS 28.044 -16.572 Tenerife|South;LPA 27.932 -15.387 Gran Canaria;ACE 28.945 -13.605 Lanzarote
# Europe/Paris FR
CDG 49.010 2.548 Paris|Charles de Gaulle;ORY 48.723 2.379 Paris|Orly;NCE 43.658 7.216 Nice;LYS 45.726 5.081 Lyon;MRS 43.436 5.215 Marseille;TLS 43.629 1.364 Toulouse;BOD 44.828 -0.715 Bordeaux;NTE 47.153 -1.611 Nantes
# Europe/Brussels BE
BRU 50.901 4.484 Brussels
# Europe/Amsterdam NL
AMS 52.309 4.764 Amsterdam;EIN 51.450 5.374 Eindhoven
# Europe/Luxembourg LU
LUX 49.627 6.212 Luxembourg
# Europe/Berlin DE
FRA 50.033 8.571 Frankfurt;MUC 48.354 11.786 Munich;BER 52.366 13.503 Berlin;HAM 53.630 9.988 Hamburg;DUS 51.290 6.767 Düsseldorf;CGN 50.866 7.143 Cologne;STR 48.690 9.222 Stuttgart
# Europe/Zurich CH
ZRH 47.465 8.549 Zurich;GVA 46.238 6.109 Geneva;BSL 47.590 7.529 Basel
# Europe/Vienna AT
VIE 48.110 16.570 Vienna;SZG 47.793 13.004 Salzburg;INN 47.260 11.344 Innsbruck
# Europe/Rome IT
FCO 41.800 12.239 Rome|Fiumicino;CIA 41.799 12.595 Rome|Ciampino;MXP 45.631 8.728 Milan|Malpensa;LIN 45.445 9.277 Milan|Linate;BGY 45.674 9.704 Milan|Bergamo;VCE 45.505 12.352 Venice;FLR 43.810 11.205 Florence;PSA 43.684 10.393 Pisa;BLQ 44.535 11.289 Bologna;NAP 40.886 14.291 Naples;BRI 41.139 16.761 Bari;CTA 37.467 15.066 Catania;PMO 38.176 13.091 Palermo;TRN 45.201 7.650 Turin;OLB 40.899 9.518 Olbia;CAG 39.251 9.054 Cagliari
# Europe/Malta MT
MLA 35.857 14.478 Malta
# Europe/Copenhagen DK
CPH 55.618 12.656 Copenhagen
# Europe/Oslo NO
OSL 60.194 11.100 Oslo;BGO 60.293 5.218 Bergen;TOS 69.683 18.919 Tromsø
# Europe/Stockholm SE
ARN 59.652 17.919 Stockholm|Arlanda;GOT 57.663 12.280 Gothenburg
# Europe/Helsinki FI
HEL 60.317 24.963 Helsinki;RVN 66.565 25.830 Rovaniemi
# Europe/Tallinn EE
TLL 59.413 24.833 Tallinn
# Europe/Riga LV
RIX 56.924 23.971 Riga
# Europe/Vilnius LT
VNO 54.634 25.286 Vilnius
# Europe/Warsaw PL
WAW 52.166 20.967 Warsaw;KRK 50.078 19.785 Kraków;GDN 54.378 18.466 Gdańsk
# Europe/Prague CZ
PRG 50.101 14.260 Prague
# Europe/Budapest HU
BUD 47.437 19.256 Budapest
# Europe/Bratislava SK
BTS 48.170 17.213 Bratislava
# Europe/Ljubljana SI
LJU 46.224 14.458 Ljubljana
# Europe/Zagreb HR
ZAG 45.743 16.069 Zagreb;SPU 43.539 16.298 Split;DBV 42.561 18.268 Dubrovnik
# Europe/Belgrade RS
BEG 44.818 20.309 Belgrade
# Europe/Podgorica ME
TGD 42.359 19.252 Podgorica;TIV 42.405 18.723 Tivat
# Europe/Tirane AL
TIA 41.415 19.721 Tirana
# Europe/Bucharest RO
OTP 44.571 26.085 Bucharest
# Europe/Sofia BG
SOF 42.697 23.411 Sofia
# Europe/Athens GR
ATH 37.936 23.944 Athens;SKG 40.520 22.971 Thessaloniki;HER 35.340 25.180 Heraklion;CHQ 35.532 24.150 Chania;JTR 36.399 25.479 Santorini;JMK 37.435 25.348 Mykonos;RHO 36.405 28.086 Rhodes;CFU 39.602 19.912 Corfu
# Europe/Istanbul TR
IST 41.262 28.742 Istanbul;SAW 40.899 29.309 Istanbul|Sabiha Gökçen;BJV 37.251 27.664 Bodrum;DLM 36.713 28.793 Dalaman;AYT 36.899 30.801 Antalya;ADB 38.292 27.157 Izmir;ASR 38.770 35.495 Kayseri;NAV 38.772 34.535 Cappadocia
# Asia/Nicosia CY
LCA 34.875 33.625 Larnaca;PFO 34.718 32.486 Paphos
# Asia/Tbilisi GE
TBS 41.669 44.955 Tbilisi
# Asia/Yerevan AM
EVN 40.147 44.396 Yerevan
# Asia/Baku AZ
GYD 40.468 50.047 Baku
# Asia/Jerusalem IL
TLV 32.011 34.887 Tel Aviv
# Asia/Amman JO
AMM 31.723 35.993 Amman
# Asia/Beirut LB
BEY 33.821 35.488 Beirut
# Asia/Riyadh SA
RUH 24.958 46.699 Riyadh;JED 21.680 39.157 Jeddah
# Asia/Kuwait KW
KWI 29.227 47.969 Kuwait City
# Asia/Bahrain BH
BAH 26.271 50.634 Bahrain
# Asia/Qatar QA
DOH 25.273 51.608 Doha
# Asia/Dubai AE
DXB 25.253 55.364 Dubai;DWC 24.896 55.161 Dubai|World Central;AUH 24.433 54.651 Abu Dhabi
# Asia/Muscat OM
MCT 23.593 58.284 Muscat
# Africa/Cairo EG
CAI 30.122 31.406 Cairo;HRG 27.178 33.799 Hurghada;SSH 27.977 34.395 Sharm El Sheikh;LXR 25.671 32.707 Luxor
# Africa/Casablanca MA
CMN 33.367 -7.590 Casablanca;RAK 31.607 -8.036 Marrakech;FEZ 33.927 -4.978 Fez
# Africa/Tunis TN
TUN 36.851 10.227 Tunis
# Africa/Accra GH
ACC 5.605 -0.167 Accra
# Africa/Dakar SN
DSS 14.671 -17.067 Dakar
# Africa/Lagos NG
LOS 6.577 3.321 Lagos;ABV 9.007 7.263 Abuja
# Africa/Addis_Ababa ET
ADD 8.978 38.799 Addis Ababa
# Africa/Nairobi KE
NBO -1.319 36.928 Nairobi;MBA -4.035 39.594 Mombasa
# Africa/Kigali RW
KGL -1.969 30.140 Kigali
# Africa/Dar_es_Salaam TZ
DAR -6.878 39.203 Dar es Salaam;ZNZ -6.222 39.225 Zanzibar;JRO -3.429 37.075 Kilimanjaro
# Africa/Johannesburg ZA
JNB -26.139 28.246 Johannesburg;CPT -33.965 18.602 Cape Town;DUR -29.614 31.120 Durban
# Africa/Windhoek NA
WDH -22.480 17.471 Windhoek
# Indian/Mauritius MU
MRU -20.430 57.684 Mauritius
# Indian/Mahe SC
SEZ -4.674 55.522 Seychelles
# Indian/Maldives MV
MLE 4.192 73.529 Malé
# Asia/Kolkata IN
DEL 28.556 77.100 Delhi;BOM 19.089 72.868 Mumbai;BLR 13.198 77.706 Bengaluru;HYD 17.240 78.429 Hyderabad;MAA 12.990 80.169 Chennai;CCU 22.655 88.447 Kolkata;AMD 23.077 72.635 Ahmedabad;PNQ 18.582 73.920 Pune;COK 10.152 76.392 Kochi;TRV 8.482 76.920 Thiruvananthapuram;GOI 15.381 73.831 Goa|Dabolim;GOX 15.744 73.861 Goa|Mopa;JAI 26.824 75.812 Jaipur;UDR 24.618 73.896 Udaipur;LKO 26.761 80.889 Lucknow;VNS 25.452 82.859 Varanasi;ATQ 31.710 74.797 Amritsar;SXR 33.987 74.774 Srinagar;IXL 34.136 77.546 Leh
# Asia/Colombo LK
CMB 7.181 79.884 Colombo
# Asia/Kathmandu NP
KTM 27.697 85.359 Kathmandu;PKR 28.184 84.014 Pokhara
# Asia/Dhaka BD
DAC 23.843 90.398 Dhaka
# Asia/Karachi PK
KHI 24.907 67.161 Karachi;LHE 31.522 74.404 Lahore;ISB 33.549 72.826 Islamabad
# Asia/Thimphu BT
PBH 27.403 89.426 Paro
# Asia/Tashkent UZ
TAS 41.258 69.281 Tashkent
# Asia/Bangkok TH
BKK 13.690 100.750 Bangkok|Suvarnabhumi;DMK 13.913 100.607 Bangkok|Don Mueang;CNX 18.767 98.963 Chiang Mai;HKT 8.113 98.317 Phuket;KBV 8.099 98.986 Krabi;USM 9.548 100.062 Koh Samui
# Asia/Ho_Chi_Minh VN
SGN 10.819 106.652 Ho Chi Minh City;HAN 21.221 105.807 Hanoi;DAD 16.044 108.199 Da Nang;PQC 10.170 103.993 Phu Quoc;CXR 11.998 109.219 Nha Trang
# Asia/Phnom_Penh KH
KTI 11.360 104.920 Phnom Penh;SAI 13.375 104.223 Siem Reap
# Asia/Vientiane LA
VTE 17.988 102.563 Vientiane;LPQ 19.898 102.161 Luang Prabang
# Asia/Singapore SG
SIN 1.360 103.990 Singapore
# Asia/Kuala_Lumpur MY
KUL 2.746 101.710 Kuala Lumpur;PEN 5.297 100.277 Penang;LGK 6.330 99.729 Langkawi
# Asia/Kuching MY
BKI 5.937 116.051 Kota Kinabalu;KCH 1.485 110.347 Kuching
# Asia/Jakarta ID
CGK -6.126 106.656 Jakarta;YIA -7.905 110.057 Yogyakarta;SUB -7.380 112.787 Surabaya
# Asia/Makassar ID
DPS -8.748 115.167 Bali;LOP -8.757 116.277 Lombok;LBJ -8.487 119.889 Labuan Bajo
# Asia/Manila PH
MNL 14.509 121.020 Manila;CEB 10.308 123.979 Cebu;MPH 11.925 121.954 Boracay;PPS 9.742 118.759 Puerto Princesa;CRK 15.186 120.560 Clark
# Asia/Hong_Kong HK
HKG 22.309 113.915 Hong Kong
# Asia/Macau MO
MFM 22.150 113.592 Macau
# Asia/Taipei TW
TPE 25.078 121.233 Taipei|Taoyuan;TSA 25.070 121.552 Taipei|Songshan;KHH 22.577 120.350 Kaohsiung
# Asia/Shanghai CN
PEK 40.080 116.585 Beijing|Capital;PKX 39.509 116.411 Beijing|Daxing;PVG 31.143 121.805 Shanghai|Pudong;SHA 31.198 121.336 Shanghai|Hongqiao;CAN 23.392 113.299 Guangzhou;SZX 22.639 113.811 Shenzhen;CTU 30.578 103.947 Chengdu|Shuangliu;TFU 30.313 104.441 Chengdu|Tianfu;XIY 34.447 108.752 Xi'an;HGH 30.229 120.434 Hangzhou;NKG 31.742 118.862 Nanjing;CKG 29.719 106.642 Chongqing;KMG 25.102 102.929 Kunming;XMN 24.544 118.128 Xiamen;SYX 18.303 109.412 Sanya
# Asia/Seoul KR
ICN 37.460 126.441 Seoul|Incheon;GMP 37.558 126.791 Seoul|Gimpo;PUS 35.180 128.938 Busan;CJU 33.511 126.493 Jeju
# Asia/Tokyo JP
HND 35.553 139.781 Tokyo|Haneda;NRT 35.765 140.386 Tokyo|Narita;KIX 34.427 135.244 Osaka|Kansai;ITM 34.785 135.438 Osaka|Itami;UKB 34.633 135.224 Kobe;NGO 34.858 136.805 Nagoya;CTS 42.775 141.692 Sapporo;FUK 33.586 130.451 Fukuoka;OKA 26.196 127.646 Okinawa;KOJ 31.803 130.719 Kagoshima;HIJ 34.436 132.919 Hiroshima;KMQ 36.394 136.407 Kanazawa;SDJ 38.140 140.917 Sendai;HKD 41.770 140.822 Hakodate;KMJ 32.837 130.855 Kumamoto;NGS 32.917 129.914 Nagasaki;TAK 34.214 134.016 Takamatsu;MYJ 33.827 132.700 Matsuyama;ISG 24.396 124.245 Ishigaki
# Asia/Ulaanbaatar MN
UBN 47.647 106.820 Ulaanbaatar
# Asia/Almaty KZ
ALA 43.352 77.040 Almaty
# Pacific/Guam GU
GUM 13.484 144.796 Guam
# Australia/Sydney AU
SYD -33.946 151.177 Sydney;CBR -35.307 149.195 Canberra
# Australia/Melbourne AU
MEL -37.673 144.843 Melbourne;AVV -38.039 144.469 Melbourne|Avalon
# Australia/Brisbane AU
BNE -27.384 153.118 Brisbane;OOL -28.164 153.505 Gold Coast;CNS -16.886 145.755 Cairns;HTI -20.358 148.952 Hamilton Island
# Australia/Adelaide AU
ADL -34.945 138.531 Adelaide
# Australia/Darwin AU
DRW -12.415 130.877 Darwin;AYQ -25.186 130.976 Uluru
# Australia/Perth AU
PER -31.940 115.967 Perth
# Australia/Hobart AU
HBA -42.836 147.510 Hobart
# Pacific/Auckland NZ
AKL -37.008 174.792 Auckland;WLG -41.327 174.805 Wellington;CHC -43.489 172.532 Christchurch;ZQN -45.021 168.739 Queenstown
# Pacific/Fiji FJ
NAN -17.755 177.443 Fiji
# Pacific/Tahiti PF
PPT -17.554 -149.607 Tahiti;BOB -16.444 -151.751 Bora Bora
"""

/// Smaller ones, and a few that have closed but turn up in old flights.
let moreAirports = """
# America/Los_Angeles US
SBP 35.237 -120.642 San Luis Obispo;BFL 35.434 -119.057 Bakersfield;SCK 37.894 -121.238 Stockton;RDD 40.509 -122.293 Redding;ACV 40.978 -124.109 Arcata;MMH 37.624 -118.838 Mammoth Lakes;TVL 38.894 -119.995 South Lake Tahoe;STS 38.509 -122.813 Santa Rosa;SMX 34.899 -120.457 Santa Maria;CRQ 33.128 -117.280 Carlsbad;EUG 44.124 -123.212 Eugene;MFR 42.374 -122.873 Medford;RDM 44.254 -121.150 Redmond, Oregon;OTH 43.417 -124.246 North Bend;PSC 46.265 -119.119 Pasco;YKM 46.568 -120.544 Yakima;EAT 47.399 -120.207 Wenatchee;ALW 46.095 -118.288 Walla Walla;PUW 46.744 -117.110 Pullman;BLI 48.793 -122.538 Bellingham;PAE 47.906 -122.282 Everett;BFI 47.530 -122.302 Seattle|Boeing Field;LWS 46.375 -117.015 Lewiston;EKO 40.825 -115.792 Elko
# America/Denver US
GJT 39.122 -108.527 Grand Junction;DRO 37.152 -107.754 Durango;MTJ 38.510 -107.894 Montrose;GUC 38.534 -106.933 Gunnison;HDN 40.481 -107.218 Hayden;EGE 39.643 -106.918 Vail;TEX 37.954 -107.909 Telluride;CEZ 37.303 -108.628 Cortez;PUB 38.289 -104.497 Pueblo;PVU 40.219 -111.723 Provo;OGD 41.196 -112.012 Ogden;SGU 37.036 -113.510 St. George;CNY 38.755 -109.755 Moab;CDC 37.701 -113.099 Cedar City;CPR 42.908 -106.464 Casper;COD 44.520 -109.024 Cody;CYS 41.156 -104.812 Cheyenne;RIW 43.064 -108.460 Riverton;GCC 44.349 -105.539 Gillette;RKS 41.594 -109.065 Rock Springs;BIL 45.808 -108.543 Billings;GTF 47.482 -111.371 Great Falls;HLN 46.607 -111.983 Helena;MSO 46.916 -114.091 Missoula;BTM 45.955 -112.497 Butte;WYS 44.688 -111.118 West Yellowstone;ROW 33.302 -104.531 Roswell;HOB 32.688 -103.217 Hobbs;FMN 36.741 -108.230 Farmington;RAP 44.045 -103.057 Rapid City
# America/Boise US
IDA 43.515 -112.071 Idaho Falls;SUN 43.504 -114.296 Sun Valley;TWF 42.482 -114.488 Twin Falls;PIH 42.910 -112.596 Pocatello
# America/Phoenix US
AZA 33.308 -111.655 Phoenix|Mesa Gateway;YUM 32.657 -114.606 Yuma;PRC 34.655 -112.420 Prescott;GCN 35.952 -112.147 Grand Canyon;PGA 36.926 -111.448 Page
# America/Chicago US
AMA 35.219 -101.706 Amarillo;LBB 33.664 -101.823 Lubbock;MAF 31.943 -102.202 Midland;ABI 32.411 -99.682 Abilene;SJT 31.358 -100.496 San Angelo;ACT 31.611 -97.231 Waco;GRK 31.067 -97.829 Killeen;CLL 30.589 -96.364 College Station;CRP 27.770 -97.501 Corpus Christi;BRO 25.907 -97.426 Brownsville;HRL 26.229 -97.654 Harlingen;MFE 26.176 -98.239 McAllen;LRD 27.544 -99.462 Laredo;DRT 29.374 -100.927 Del Rio;BPT 29.951 -94.021 Beaumont;TYR 32.354 -95.402 Tyler;GGG 32.384 -94.711 Longview;SPS 33.989 -98.492 Wichita Falls;TXK 33.454 -93.991 Texarkana;LCH 30.126 -93.223 Lake Charles;LFT 30.205 -91.988 Lafayette, Louisiana;BTR 30.533 -91.150 Baton Rouge;SHV 32.447 -93.826 Shreveport;MLU 32.511 -92.038 Monroe;AEX 31.327 -92.549 Alexandria, Louisiana;JAN 32.311 -90.076 Jackson, Mississippi;GPT 30.407 -89.070 Gulfport;GTR 33.450 -88.591 Columbus, Mississippi;MEI 32.333 -88.752 Meridian;MOB 30.691 -88.243 Mobile;MGM 32.301 -86.394 Montgomery;DHN 31.321 -85.450 Dothan;PNS 30.473 -87.187 Pensacola;VPS 30.483 -86.525 Destin;ECP 30.358 -85.799 Panama City, Florida;LIT 34.729 -92.224 Little Rock;XNA 36.282 -94.307 Bentonville;FSM 35.337 -94.367 Fort Smith;LAW 34.568 -98.417 Lawton;SWO 36.161 -97.086 Stillwater;ICT 37.650 -97.433 Wichita;MHK 39.141 -96.671 Manhattan, Kansas;GCK 37.928 -100.724 Garden City;SGF 37.246 -93.389 Springfield, Missouri;JLN 37.152 -94.498 Joplin;COU 38.818 -92.220 Columbia, Missouri;BLV 38.545 -89.835 St. Louis|MidAmerica;SPI 39.844 -89.678 Springfield, Illinois;PIA 40.664 -89.693 Peoria;BMI 40.477 -88.916 Bloomington, Illinois;CMI 40.039 -88.278 Champaign;MLI 41.449 -90.508 Moline;RFD 42.195 -89.097 Rockford;CID 41.885 -91.711 Cedar Rapids;DBQ 42.402 -90.710 Dubuque;ALO 42.557 -92.400 Waterloo;SUX 42.403 -96.384 Sioux City;LNK 40.851 -96.759 Lincoln;GRI 40.968 -98.310 Grand Island;FSD 43.582 -96.742 Sioux Falls;ABR 45.449 -98.422 Aberdeen, South Dakota;FAR 46.921 -96.816 Fargo;GFK 47.949 -97.176 Grand Forks;BIS 46.773 -100.746 Bismarck;MOT 48.259 -101.280 Minot;XWA 48.258 -103.749 Williston;DLH 46.842 -92.194 Duluth;RST 43.908 -92.500 Rochester, Minnesota;STC 45.547 -94.060 St. Cloud;BJI 47.509 -94.934 Bemidji;BRD 46.398 -94.138 Brainerd;INL 48.566 -93.403 International Falls;GRB 44.485 -88.130 Green Bay;ATW 44.258 -88.519 Appleton;CWA 44.778 -89.667 Wausau;EAU 44.866 -91.484 Eau Claire;LSE 43.879 -91.257 La Crosse;RHI 45.631 -89.467 Rhinelander;OWB 37.740 -87.167 Owensboro;PAH 37.061 -88.774 Paducah;EVV 38.037 -87.532 Evansville;MSL 34.745 -87.610 Muscle Shoals
# America/New_York US
CAE 33.939 -81.120 Columbia, South Carolina;GSP 34.896 -82.219 Greenville;MYR 33.680 -78.928 Myrtle Beach;HHH 32.224 -80.697 Hilton Head;FLO 34.185 -79.724 Florence, South Carolina;GSO 36.098 -79.937 Greensboro;ILM 34.271 -77.903 Wilmington, North Carolina;AVL 35.436 -82.542 Asheville;FAY 34.991 -78.880 Fayetteville;OAJ 34.829 -77.612 Jacksonville, North Carolina;EWN 35.073 -77.043 New Bern;PGV 35.635 -77.385 Greenville, North Carolina;USA 35.388 -80.709 Concord;AGS 33.370 -81.965 Augusta;CSG 32.516 -84.939 Columbus, Georgia;ABY 31.536 -84.194 Albany, Georgia;VLD 30.782 -83.277 Valdosta;BQK 31.259 -81.466 Brunswick;TLH 30.397 -84.350 Tallahassee;GNV 29.690 -82.272 Gainesville;DAB 29.180 -81.058 Daytona Beach;MLB 28.103 -80.645 Melbourne, Florida;SFB 28.778 -81.238 Orlando|Sanford;SRQ 27.395 -82.554 Sarasota;PIE 27.910 -82.687 St. Petersburg, Florida;PGD 26.920 -81.991 Punta Gorda;VRB 27.656 -80.418 Vero Beach;LAL 27.989 -82.019 Lakeland;APF 26.153 -81.775 Naples, Florida;TYS 35.811 -83.994 Knoxville;CHA 35.035 -85.204 Chattanooga;TRI 36.475 -82.407 Bristol, Tennessee;LEX 38.037 -84.606 Lexington;ROA 37.325 -79.975 Roanoke;LYH 37.327 -79.200 Lynchburg;CHO 38.139 -78.453 Charlottesville;SHD 38.264 -78.896 Staunton;PHF 37.132 -76.493 Newport News;SBY 38.341 -75.510 Salisbury, Maryland;HGR 39.708 -77.730 Hagerstown;CRW 38.373 -81.593 Charleston, West Virginia;HTS 38.367 -82.558 Huntington;MGW 39.643 -79.916 Morgantown;CKB 39.297 -80.228 Clarksburg;ILG 39.679 -75.607 Wilmington, Delaware;ACY 39.458 -74.577 Atlantic City;TTN 40.277 -74.813 Trenton;ABE 40.652 -75.440 Allentown;MDT 40.194 -76.763 Harrisburg;LNS 40.122 -76.296 Lancaster;AVP 41.338 -75.723 Scranton;IPT 41.242 -76.922 Williamsport;SCE 40.849 -77.849 State College;AOO 40.296 -78.320 Altoona;JST 40.316 -78.834 Johnstown;ERI 42.083 -80.174 Erie;LBE 40.276 -79.405 Latrobe;ELM 42.160 -76.892 Elmira;ITH 42.491 -76.458 Ithaca;BGM 42.209 -75.980 Binghamton;IAG 43.107 -78.946 Niagara Falls;SWF 41.504 -74.105 Newburgh;ISP 40.795 -73.100 Islip;PBG 44.651 -73.468 Plattsburgh;ART 43.992 -76.022 Watertown;OGS 44.682 -75.465 Ogdensburg;SLK 44.385 -74.206 Saranac Lake;HVN 41.264 -72.887 New Haven;ORH 42.267 -71.876 Worcester;ACK 41.253 -70.060 Nantucket;MVY 41.393 -70.614 Martha's Vineyard;HYA 41.669 -70.280 Hyannis;PVC 42.072 -70.221 Provincetown;BID 41.168 -71.578 Block Island;PSM 43.078 -70.823 Portsmouth;LEB 43.626 -72.304 Lebanon;BGR 44.807 -68.828 Bangor;BHB 44.450 -68.362 Bar Harbor;PQI 46.689 -68.045 Presque Isle;RKD 44.060 -69.099 Rockland;CAK 40.916 -81.442 Akron;DAY 39.902 -84.219 Dayton;TOL 41.587 -83.808 Toledo;YNG 41.261 -80.679 Youngstown;LCK 39.814 -82.928 Columbus|Rickenbacker
# America/Detroit US
FNT 42.966 -83.744 Flint;LAN 42.779 -84.587 Lansing;AZO 42.235 -85.552 Kalamazoo;MKG 43.170 -86.238 Muskegon;MBS 43.533 -84.080 Saginaw;TVC 44.741 -85.582 Traverse City;PLN 45.571 -84.797 Pellston;APN 45.078 -83.560 Alpena;CIU 46.251 -84.472 Sault Ste. Marie, Michigan;ESC 45.723 -87.094 Escanaba;MQT 46.354 -87.395 Marquette;CMX 47.168 -88.489 Hancock
# America/Indiana/Indianapolis US
FWA 40.978 -85.195 Fort Wayne;SBN 41.709 -86.317 South Bend;LAF 40.412 -86.937 Lafayette, Indiana
# America/Anchorage US
ADQ 57.750 -152.494 Kodiak;BET 60.780 -161.838 Bethel;OME 64.512 -165.445 Nome;OTZ 66.885 -162.599 Kotzebue;BRW 71.285 -156.766 Utqiagvik;SCC 70.195 -148.465 Deadhorse;AKN 58.677 -156.649 King Salmon;DLG 59.045 -158.505 Dillingham;ENA 60.573 -151.245 Kenai;HOM 59.646 -151.477 Homer;CDV 60.492 -145.478 Cordova;VDZ 61.134 -146.248 Valdez;DUT 53.900 -166.544 Unalaska
# America/Juneau US
KTN 55.356 -131.714 Ketchikan;SIT 57.047 -135.362 Sitka;WRG 56.484 -132.370 Wrangell;PSG 56.802 -132.945 Petersburg;YAK 59.503 -139.660 Yakutat;GST 58.425 -135.707 Gustavus
# America/Adak US
ADK 51.878 -176.646 Adak
# Pacific/Honolulu US
MKK 21.153 -157.096 Molokai;LNY 20.786 -156.951 Lanai;JHM 20.963 -156.673 Kapalua;MUE 20.001 -155.668 Waimea
# America/Vancouver CA
YXX 49.025 -122.361 Abbotsford;YCD 49.052 -123.870 Nanaimo;YQQ 49.711 -124.887 Comox;YKA 50.702 -120.444 Kamloops;YXS 53.889 -122.679 Prince George;YXT 54.469 -128.576 Terrace;YPR 54.286 -130.445 Prince Rupert;YYF 49.463 -119.602 Penticton;YCG 49.296 -117.632 Castlegar;YZT 50.681 -127.367 Port Hardy;YZP 53.254 -131.814 Sandspit;YYD 54.825 -127.183 Smithers;CXH 49.294 -123.111 Vancouver|Harbour
# America/Edmonton CA
YQL 49.630 -112.800 Lethbridge;YXH 50.019 -110.721 Medicine Hat;YMM 56.653 -111.222 Fort McMurray;YQU 55.180 -118.885 Grande Prairie;YXC 49.611 -115.782 Cranbrook;YZF 62.463 -114.440 Yellowknife;YEV 68.304 -133.483 Inuvik
# America/Whitehorse CA
YXY 60.710 -135.067 Whitehorse;YDA 64.043 -139.128 Dawson City
# America/Regina CA
YQR 50.432 -104.666 Regina;YXE 52.171 -106.700 Saskatoon
# America/Winnipeg CA
YBR 49.910 -99.952 Brandon;YTH 55.801 -97.864 Thompson;YYQ 58.739 -94.065 Churchill
# America/Toronto CA
YHM 43.174 -79.935 Hamilton, Ontario;YKF 43.461 -80.379 Kitchener;YXU 43.036 -81.154 London, Ontario;YQG 42.276 -82.956 Windsor;YGK 44.225 -76.597 Kingston, Ontario;YSB 46.625 -80.799 Sudbury;YTS 48.570 -81.377 Timmins;YYB 46.364 -79.423 North Bay;YAM 46.485 -84.509 Sault Ste. Marie;YQT 48.372 -89.324 Thunder Bay;YHU 45.518 -73.417 Montreal|Saint-Hubert;YBG 48.331 -70.996 Saguenay;YUY 48.206 -78.836 Rouyn-Noranda;YVO 48.053 -77.783 Val-d'Or;YZV 50.223 -66.266 Sept-Îles;YYY 48.609 -68.208 Mont-Joli;YGP 48.775 -64.479 Gaspé;YFB 63.756 -68.556 Iqaluit
# America/Halifax CA
YQM 46.112 -64.679 Moncton;YFC 45.869 -66.537 Fredericton;YSJ 45.316 -65.890 Saint John;YQY 46.161 -60.048 Sydney, Nova Scotia;YYG 46.290 -63.121 Charlottetown;YYR 53.319 -60.426 Goose Bay;YGR 47.425 -61.778 Îles-de-la-Madeleine
# America/St_Johns CA
YQX 48.937 -54.568 Gander;YDF 49.211 -57.391 Deer Lake
# America/Miquelon PM
FSP 46.763 -56.174 Saint-Pierre
# America/Mexico_City MX
QRO 20.617 -100.186 Querétaro;BJX 20.993 -101.481 León;SLP 22.254 -100.931 San Luis Potosí;AGU 21.706 -102.318 Aguascalientes;MLM 19.850 -101.025 Morelia;PBC 19.158 -98.371 Puebla;TLC 19.337 -99.566 Toluca;VER 19.146 -96.187 Veracruz;ACA 16.757 -99.754 Acapulco;ZIH 17.602 -101.461 Zihuatanejo;HUX 15.775 -96.263 Huatulco;PXM 15.877 -97.089 Puerto Escondido;ZLO 19.145 -104.559 Manzanillo;TGZ 16.562 -93.026 Tuxtla Gutiérrez;TAP 14.794 -92.370 Tapachula;VSA 17.997 -92.817 Villahermosa;TAM 22.296 -97.866 Tampico;ZCL 22.897 -102.687 Zacatecas
# America/Monterrey MX
TRC 25.568 -103.411 Torreón;SLW 25.549 -100.929 Saltillo;DGO 24.124 -104.528 Durango, Mexico
# America/Chihuahua MX
CUU 28.703 -105.965 Chihuahua
# America/Ciudad_Juarez MX
CJS 31.636 -106.429 Ciudad Juárez
# America/Hermosillo MX
HMO 29.096 -111.048 Hermosillo
# America/Mazatlan MX
CUL 24.765 -107.475 Culiacán;LMM 25.685 -109.081 Los Mochis;LAP 24.073 -110.362 La Paz, Mexico;LTO 25.989 -111.348 Loreto
# America/Tijuana MX
MXL 32.631 -115.242 Mexicali
# America/Merida MX
CME 18.654 -91.799 Ciudad del Carmen;CPE 19.817 -90.500 Campeche
# America/Puerto_Rico PR
BQN 18.495 -67.129 Aguadilla;PSE 18.008 -66.563 Ponce;VQS 18.135 -65.494 Vieques
# America/Nassau BS
FPO 26.559 -78.695 Freeport;ELH 25.475 -76.683 North Eleuthera;GGT 23.563 -75.878 George Town, Exuma;MHH 26.511 -77.083 Marsh Harbour;TCB 26.745 -77.391 Treasure Cay
# America/Santo_Domingo DO
STI 19.406 -70.605 Santiago, Dominican Republic;POP 19.758 -70.570 Puerto Plata;LRM 18.451 -68.912 La Romana;AZS 19.267 -69.742 Samaná
# America/Port-au-Prince HT
PAP 18.580 -72.293 Port-au-Prince;CAP 19.733 -72.195 Cap-Haïtien
# America/Havana CU
VRA 23.034 -81.435 Varadero;HOG 20.786 -76.315 Holguín;SCU 19.970 -75.835 Santiago de Cuba
# America/Tortola VG
EIS 18.445 -64.543 Tortola
# America/Anguilla AI
AXA 18.205 -63.055 Anguilla
# America/St_Kitts KN
SKB 17.311 -62.719 St. Kitts;NEV 17.206 -62.590 Nevis
# America/Antigua AG
ANU 17.137 -61.793 Antigua
# America/Guadeloupe GP
PTP 16.265 -61.532 Pointe-à-Pitre
# America/St_Barthelemy BL
SBH 17.904 -62.844 St. Barts
# America/Dominica DM
DOM 15.547 -61.300 Dominica
# America/Martinique MQ
FDF 14.591 -61.003 Fort-de-France
# America/St_Lucia LC
UVF 13.733 -60.953 St. Lucia|Hewanorra;SLU 14.020 -60.993 St. Lucia|Castries
# America/St_Vincent VC
SVD 13.157 -61.150 St. Vincent
# America/Grenada GD
GND 12.004 -61.786 Grenada
# America/Port_of_Spain TT
POS 10.595 -61.337 Port of Spain;TAB 11.150 -60.832 Tobago
# America/Kralendijk BQ
BON 12.131 -68.269 Bonaire
# America/Cayman KY
CYB 19.687 -79.883 Cayman Brac
# America/Tegucigalpa HN
XPL 14.382 -87.621 Tegucigalpa|Comayagua;TGU 14.061 -87.217 Tegucigalpa;SAP 15.453 -87.924 San Pedro Sula;RTB 16.317 -86.523 Roatán
# America/Managua NI
MGA 12.142 -86.168 Managua
# America/Guatemala GT
FRS 16.914 -89.866 Flores
# America/Panama PA
PAC 8.973 -79.556 Panama City|Albrook;DAV 8.391 -82.435 David;BOC 9.341 -82.251 Bocas del Toro
# America/Bogota CO
CLO 3.543 -76.382 Cali;BAQ 10.890 -74.781 Barranquilla;SMR 11.120 -74.231 Santa Marta;PEI 4.813 -75.740 Pereira;BGA 7.127 -73.185 Bucaramanga;CUC 7.928 -72.512 Cúcuta;ADZ 12.584 -81.711 San Andrés;LET -4.194 -69.943 Leticia;AXM 4.453 -75.766 Armenia, Colombia;MZL 5.030 -75.465 Manizales
# America/Caracas VE
CCS 10.603 -66.991 Caracas;PMV 10.913 -63.967 Porlamar;MAR 10.558 -71.728 Maracaibo;VLN 10.150 -67.928 Valencia, Venezuela
# America/Guyana GY
GEO 6.499 -58.254 Georgetown
# America/Paramaribo SR
PBM 5.453 -55.188 Paramaribo
# America/Cayenne GF
CAY 4.820 -52.360 Cayenne
# America/Guayaquil EC
CUE -2.889 -78.984 Cuenca;MEC -0.946 -80.679 Manta
# Pacific/Galapagos EC
GPS -0.454 -90.266 Galápagos|Baltra;SCY -0.910 -89.617 Galápagos|San Cristóbal
# America/Lima PE
AQP -16.341 -71.583 Arequipa;IQT -3.785 -73.309 Iquitos;PIU -5.206 -80.616 Piura;TRU -8.081 -79.109 Trujillo;CIX -6.787 -79.828 Chiclayo;JUL -15.467 -70.158 Juliaca;PEM -12.614 -69.229 Puerto Maldonado;TCQ -18.053 -70.276 Tacna;CJA -7.139 -78.489 Cajamarca;TPP -6.509 -76.373 Tarapoto
# America/La_Paz BO
LPB -16.513 -68.192 La Paz;VVI -17.645 -63.135 Santa Cruz de la Sierra;CBB -17.421 -66.177 Cochabamba;SRE -19.247 -65.150 Sucre;UYU -20.446 -66.848 Uyuni
# America/Santiago CL
IQQ -20.535 -70.181 Iquique;ANF -23.445 -70.445 Antofagasta;CJC -22.498 -68.904 Calama;ARI -18.348 -70.339 Arica;LSC -29.916 -71.200 La Serena;CPO -27.261 -70.779 Copiapó;CCP -36.773 -73.063 Concepción;ZCO -38.926 -72.651 Temuco;PMC -41.439 -73.094 Puerto Montt;ZAL -39.650 -73.086 Valdivia
# America/Punta_Arenas CL
PUQ -53.003 -70.855 Punta Arenas;PNT -51.672 -72.528 Puerto Natales;BBA -45.916 -71.689 Balmaceda
# Pacific/Easter CL
IPC -27.165 -109.422 Easter Island
# America/Argentina/Buenos_Aires AR
MDQ -37.934 -57.573 Mar del Plata;BHI -38.725 -62.169 Bahía Blanca;ROS -32.904 -60.785 Rosario
# America/Argentina/Cordoba AR
COR -31.324 -64.208 Córdoba, Argentina;IGR -25.737 -54.473 Puerto Iguazú;PSS -27.386 -55.971 Posadas;RES -27.450 -59.056 Resistencia;NQN -38.949 -68.156 Neuquén
# America/Argentina/Salta AR
SLA -24.856 -65.486 Salta;BRC -41.151 -71.158 Bariloche
# America/Argentina/Jujuy AR
JUJ -24.393 -65.098 Jujuy
# America/Argentina/Tucuman AR
TUC -26.841 -65.105 Tucumán
# America/Argentina/Mendoza AR
MDZ -32.832 -68.793 Mendoza
# America/Argentina/Catamarca AR
CRD -45.785 -67.466 Comodoro Rivadavia;REL -43.211 -65.270 Trelew;PMY -42.759 -65.103 Puerto Madryn
# America/Argentina/Rio_Gallegos AR
FTE -50.280 -72.053 El Calafate;RGL -51.609 -69.313 Río Gallegos
# America/Argentina/Ushuaia AR
USH -54.843 -68.296 Ushuaia
# America/Montevideo UY
PDP -34.855 -55.094 Punta del Este
# America/Asuncion PY
ASU -25.240 -57.519 Asunción
# Atlantic/Stanley FK
MPN -51.823 -58.447 Falkland Islands
# America/Sao_Paulo BR
VCP -23.007 -47.135 Campinas;CNF -19.624 -43.972 Belo Horizonte;PLU -19.851 -43.951 Belo Horizonte|Pampulha;CWB -25.528 -49.176 Curitiba;POA -29.994 -51.171 Porto Alegre;NVT -26.880 -48.651 Navegantes;JOI -26.225 -48.797 Joinville;VIX -20.258 -40.286 Vitória;GYN -16.632 -49.221 Goiânia;UDI -18.883 -48.225 Uberlândia;LDB -23.334 -51.130 Londrina;MGF -23.479 -52.012 Maringá;RAO -21.136 -47.777 Ribeirão Preto
# America/Bahia BR
BPS -16.439 -39.081 Porto Seguro;IOS -14.816 -39.033 Ilhéus
# America/Fortaleza BR
FOR -3.776 -38.533 Fortaleza;NAT -5.769 -35.366 Natal;JPA -7.148 -34.951 João Pessoa;SLZ -2.585 -44.234 São Luís;THE -5.060 -42.824 Teresina;JJD -2.907 -40.358 Jericoacoara
# America/Maceio BR
MCZ -9.511 -35.792 Maceió;AJU -10.984 -37.070 Aracaju
# America/Noronha BR
FEN -3.855 -32.423 Fernando de Noronha
# America/Belem BR
BEL -1.379 -48.476 Belém;MCP 0.051 -51.072 Macapá
# America/Manaus BR
MAO -3.039 -60.050 Manaus
# America/Porto_Velho BR
PVH -8.709 -63.902 Porto Velho
# America/Cuiaba BR
CGB -15.653 -56.117 Cuiabá
# America/Campo_Grande BR
CGR -20.469 -54.673 Campo Grande
# Atlantic/Reykjavik IS
RKV 64.130 -21.941 Reykjavik|Domestic;AEY 65.660 -18.073 Akureyri
# Atlantic/Faroe FO
FAE 62.064 -7.277 Faroe Islands
# America/Nuuk GL
GOH 64.191 -51.678 Nuuk;SFJ 67.011 -50.712 Kangerlussuaq;JAV 69.243 -51.057 Ilulissat
# Arctic/Longyearbyen SJ
LYR 78.246 15.466 Longyearbyen
# Europe/London GB
SEN 51.571 0.696 London|Southend;ABZ 57.202 -2.198 Aberdeen;BHD 54.618 -5.872 Belfast|City;LDY 55.043 -7.161 Derry;CWL 51.397 -3.343 Cardiff;EXT 50.734 -3.414 Exeter;SOU 50.950 -1.357 Southampton;BOH 50.780 -1.842 Bournemouth;NWI 52.676 1.283 Norwich;EMA 52.831 -1.328 East Midlands;LBA 53.866 -1.661 Leeds;HUY 53.574 -0.351 Humberside;MME 54.509 -1.429 Teesside;PIK 55.508 -4.594 Glasgow|Prestwick;DND 56.452 -3.026 Dundee;NQY 50.441 -4.995 Newquay;KOI 58.958 -2.905 Kirkwall;SYY 58.215 -6.331 Stornoway;LSI 59.879 -1.296 Shetland;ILY 55.682 -6.257 Islay;BRR 57.023 -7.443 Barra;ISC 49.913 -6.292 Isles of Scilly
# Europe/Jersey JE
JER 49.208 -2.196 Jersey
# Europe/Guernsey GG
GCI 49.435 -2.602 Guernsey
# Europe/Isle_of_Man IM
IOM 54.083 -4.624 Isle of Man
# Europe/Gibraltar GI
GIB 36.151 -5.350 Gibraltar
# Europe/Dublin IE
NOC 53.910 -8.818 Knock;KIR 52.181 -9.524 Kerry;CFN 55.044 -8.341 Donegal
# Atlantic/Madeira PT
PXO 33.071 -16.350 Porto Santo
# Atlantic/Azores PT
TER 38.762 -27.091 Terceira;HOR 38.520 -28.716 Horta;PIX 38.554 -28.441 Pico;SMA 36.971 -25.171 Santa Maria, Azores;FLW 39.455 -31.131 Flores, Azores;SJZ 38.665 -28.176 São Jorge
# Europe/Madrid ES
MAH 39.863 4.219 Menorca;SCQ 42.896 -8.415 Santiago de Compostela;VGO 42.232 -8.627 Vigo;LCG 43.302 -8.377 A Coruña;OVD 43.564 -6.035 Asturias;SDR 43.427 -3.820 Santander;EAS 43.357 -1.791 San Sebastián;PNA 42.770 -1.646 Pamplona;ZAZ 41.666 -1.042 Zaragoza;GRO 41.901 2.761 Girona;REU 41.147 1.167 Reus;GRX 37.189 -3.777 Granada;XRY 36.745 -6.060 Jerez;LEI 36.844 -2.370 Almería;RMU 37.803 -1.125 Murcia;VLL 41.706 -4.852 Valladolid
# Africa/Ceuta ES
MLN 35.280 -2.956 Melilla
# Atlantic/Canary ES
TFN 28.483 -16.342 Tenerife North;FUE 28.453 -13.864 Fuerteventura;SPC 28.626 -17.756 La Palma;VDE 27.815 -17.887 El Hierro;GMZ 28.030 -17.215 La Gomera
# Europe/Andorra AD
LEU 42.339 1.409 Andorra
# Europe/Paris FR
BVA 49.454 2.113 Paris|Beauvais;LIL 50.563 3.087 Lille;SXB 48.538 7.628 Strasbourg;BIQ 43.468 -1.531 Biarritz;MPL 43.576 3.963 Montpellier;PGF 42.740 2.871 Perpignan;CCF 43.216 2.306 Carcassonne;TLN 43.097 6.146 Toulon;GNB 45.363 5.329 Grenoble;CMF 45.638 5.880 Chambéry;CFE 45.787 3.169 Clermont-Ferrand;LIG 45.863 1.179 Limoges;BES 48.448 -4.418 Brest;RNS 48.070 -1.735 Rennes;LRH 46.179 -1.195 La Rochelle;CFR 49.173 -0.450 Caen;DOL 49.365 0.154 Deauville;AJA 41.924 8.803 Ajaccio;BIA 42.553 9.484 Bastia;CLY 42.531 8.793 Calvi;FSC 41.501 9.098 Figari;PUF 43.380 -0.419 Pau;LDE 43.179 -0.006 Lourdes;AVN 43.907 4.902 Avignon;FNI 43.757 4.416 Nîmes;RDZ 44.408 2.483 Rodez;BZR 43.324 3.354 Béziers;TUF 47.432 0.728 Tours;LBG 48.969 2.441 Paris|Le Bourget
# Europe/Brussels BE
CRL 50.460 4.453 Brussels|Charleroi;ANR 51.189 4.460 Antwerp;OST 51.199 2.862 Ostend;LGG 50.637 5.443 Liège
# Europe/Amsterdam NL
RTM 51.957 4.437 Rotterdam;GRQ 53.120 6.579 Groningen;MST 50.912 5.770 Maastricht
# Europe/Berlin DE
TXL 52.560 13.288 Berlin|Tegel;SXF 52.380 13.522 Berlin|Schönefeld;THF 52.473 13.402 Berlin|Tempelhof;HHN 49.949 7.264 Frankfurt|Hahn;NRN 51.602 6.142 Weeze;NUE 49.499 11.078 Nuremberg;HAJ 52.461 9.685 Hanover;BRE 53.047 8.787 Bremen;LEJ 51.424 12.236 Leipzig;DRS 51.133 13.767 Dresden;DTM 51.518 7.612 Dortmund;FMO 52.135 7.685 Münster;PAD 51.614 8.616 Paderborn;FMM 47.989 10.240 Memmingen;FDH 47.671 9.511 Friedrichshafen;FKB 48.779 8.081 Karlsruhe;SCN 49.215 7.110 Saarbrücken;ERF 50.980 10.958 Erfurt;KSF 51.417 9.385 Kassel;RLG 53.918 12.278 Rostock;GWT 54.913 8.340 Sylt;LBC 53.805 10.719 Lübeck;HDF 53.879 14.152 Heringsdorf
# Europe/Zurich CH
BRN 46.914 7.499 Bern;LUG 46.004 8.911 Lugano;SIR 46.220 7.327 Sion;ACH 47.485 9.561 St. Gallen
# Europe/Vienna AT
GRZ 46.991 15.440 Graz;LNZ 48.233 14.188 Linz;KLU 46.643 14.338 Klagenfurt
# Europe/Rome IT
TSF 45.648 12.194 Venice|Treviso;VRN 45.396 10.889 Verona;GOA 44.413 8.838 Genoa;PMF 44.825 10.296 Parma;RMI 44.020 12.612 Rimini;AOI 43.616 13.362 Ancona;PEG 43.096 12.513 Perugia;PSR 42.432 14.181 Pescara;TRS 45.828 13.472 Trieste;BDS 40.658 17.947 Brindisi;SUF 38.905 16.242 Lamezia Terme;REG 38.071 15.652 Reggio Calabria;CRV 38.997 17.080 Crotone;TPS 37.911 12.488 Trapani;CIY 36.995 14.607 Comiso;AHO 40.632 8.291 Alghero;PNL 36.817 11.969 Pantelleria;LMP 35.498 12.618 Lampedusa;FRL 44.195 12.070 Forlì;BZO 46.460 11.326 Bolzano;CUF 44.547 7.623 Cuneo;EBA 42.760 10.239 Elba;QSR 40.620 14.911 Salerno
# Europe/Copenhagen DK
BLL 55.740 9.152 Billund;AAL 57.093 9.849 Aalborg;AAR 56.300 10.619 Aarhus;RNE 55.063 14.760 Bornholm;KRP 56.297 9.125 Karup
# Europe/Oslo NO
TRF 59.187 10.259 Oslo|Torp;SVG 58.877 5.638 Stavanger;TRD 63.458 10.924 Trondheim;AES 62.563 6.120 Ålesund;KRS 58.204 8.085 Kristiansand;HAU 59.345 5.208 Haugesund;BOO 67.269 14.365 Bodø;EVE 68.491 16.678 Harstad/Narvik;ALF 69.976 23.372 Alta;KKN 69.726 29.891 Kirkenes;MOL 62.745 7.263 Molde;KSU 63.112 7.825 Kristiansund;LKN 68.153 13.609 Leknes;SVJ 68.243 14.669 Svolvær;HFT 70.680 23.669 Hammerfest
# Europe/Stockholm SE
BMA 59.354 17.942 Stockholm|Bromma;NYO 58.789 16.912 Stockholm|Skavsta;VST 59.589 16.634 Stockholm|Västerås;MMX 55.536 13.376 Malmö;LLA 65.544 22.122 Luleå;UME 63.792 20.283 Umeå;OSD 63.194 14.500 Östersund;VBY 57.663 18.346 Visby;KRN 67.822 20.337 Kiruna;SDL 62.528 17.444 Sundsvall;LPI 58.406 15.681 Linköping;NRK 58.586 16.251 Norrköping;VXO 56.929 14.728 Växjö;KLR 56.686 16.288 Kalmar;JKG 57.758 14.069 Jönköping;ORB 59.224 15.038 Örebro;RNB 56.267 15.265 Ronneby;AGH 56.296 12.847 Ängelholm;SFT 64.625 21.077 Skellefteå;SCR 61.159 12.842 Sälen
# Europe/Helsinki FI
TMP 61.414 23.604 Tampere;TKU 60.514 22.263 Turku;OUL 64.930 25.355 Oulu;KUO 63.007 27.798 Kuopio;VAA 63.051 21.762 Vaasa;KTT 67.701 24.847 Kittilä;IVL 68.607 27.405 Ivalo;KAO 65.988 29.239 Kuusamo;JOE 62.663 29.608 Joensuu;JYV 62.400 25.678 Jyväskylä;KEM 65.779 24.582 Kemi
# Europe/Mariehamn AX
MHQ 60.122 19.898 Mariehamn
# Europe/Tallinn EE
TAY 58.307 26.690 Tartu
# Europe/Vilnius LT
KUN 54.964 24.085 Kaunas;PLQ 55.973 21.094 Palanga
# Europe/Warsaw PL
WMI 52.451 20.652 Warsaw|Modlin;KTW 50.474 19.080 Katowice;WRO 51.103 16.886 Wrocław;POZ 52.421 16.826 Poznań;RZE 50.110 22.019 Rzeszów;LUZ 51.240 22.714 Lublin;SZZ 53.585 14.902 Szczecin;BZG 53.097 17.978 Bydgoszcz;LCJ 51.722 19.398 Łódź
# Europe/Prague CZ
BRQ 49.151 16.694 Brno;OSR 49.696 18.111 Ostrava;KLV 50.203 12.915 Karlovy Vary;PED 50.013 15.739 Pardubice
# Europe/Bratislava SK
KSC 48.663 21.241 Košice;TAT 49.073 20.241 Poprad
# Europe/Budapest HU
DEB 47.489 21.615 Debrecen
# Europe/Zagreb HR
ZAD 44.108 15.347 Zadar;PUY 44.894 13.922 Pula;RJK 45.217 14.570 Rijeka;OSI 45.463 18.810 Osijek
# Europe/Belgrade RS
INI 43.337 21.854 Niš;KVO 43.818 20.587 Kraljevo
# Europe/Belgrade XK
PRN 42.573 21.036 Pristina
# Europe/Sarajevo BA
SJJ 43.825 18.331 Sarajevo;TZL 44.459 18.725 Tuzla;OMO 43.283 17.846 Mostar;BNX 44.941 17.298 Banja Luka
# Europe/Skopje MK
SKP 41.962 21.621 Skopje;OHD 41.180 20.742 Ohrid
# Europe/Bucharest RO
BBU 44.503 26.102 Bucharest|Băneasa;CLJ 46.785 23.686 Cluj-Napoca;TSR 45.810 21.338 Timișoara;IAS 47.179 27.621 Iași;SBZ 45.786 24.091 Sibiu;CRA 44.318 23.889 Craiova;BCM 46.522 26.910 Bacău;OMR 47.025 21.903 Oradea;SCV 47.687 26.354 Suceava;CND 44.362 28.488 Constanța;TGM 46.468 24.413 Târgu Mureș;GHV 45.705 25.523 Brașov
# Europe/Chisinau MD
RMO 46.928 28.931 Chișinău
# Europe/Sofia BG
VAR 43.232 27.825 Varna;BOJ 42.570 27.515 Burgas;PDV 42.068 24.851 Plovdiv
# Europe/Athens GR
KGS 36.793 27.092 Kos;ZTH 37.751 20.884 Zakynthos;EFL 38.120 20.500 Kefalonia;PAS 37.010 25.128 Paros;JNX 37.081 25.368 Naxos;MLO 36.697 24.477 Milos;SMI 37.690 26.912 Samos;MJT 39.057 26.599 Lesbos;JKH 38.343 26.141 Chios;KLX 37.068 22.026 Kalamata;PVK 38.926 20.765 Preveza;JSI 39.177 23.504 Skiathos;VOL 39.220 22.794 Volos;KVA 40.913 24.619 Kavala;AXD 40.856 25.956 Alexandroupoli;IOA 39.696 20.823 Ioannina;AOK 35.421 27.146 Karpathos;LXS 39.917 25.236 Lemnos;JSH 35.216 26.101 Sitia;GPA 38.151 21.426 Patras;JTY 36.580 26.376 Astypalaia;LRS 37.185 26.800 Leros;JSY 37.423 24.951 Syros;JIK 37.683 26.347 Ikaria;KIT 36.274 23.017 Kythira
# Europe/Istanbul TR
ISL 40.977 28.814 Istanbul|Atatürk;ESB 40.128 32.995 Ankara;GZT 36.947 37.479 Gaziantep;TZX 40.995 39.790 Trabzon;SZF 41.254 36.567 Samsun;KYA 37.979 32.562 Konya;ADA 36.982 35.280 Adana;COV 36.900 35.065 Adana|Çukurova;DIY 37.894 40.201 Diyarbakır;ERZ 39.957 41.170 Erzurum;VAN 38.468 43.332 Van;HTY 36.363 36.282 Hatay;MLX 38.435 38.091 Malatya;EZS 38.607 39.291 Elazığ;GZP 36.299 32.301 Gazipaşa;BAL 37.929 41.117 Batman;MQM 37.223 40.632 Mardin;GNY 37.446 38.896 Şanlıurfa;RZV 41.178 40.851 Rize;KSY 40.562 43.115 Kars;EDO 39.555 27.014 Edremit;YEI 40.255 29.563 Bursa
# Asia/Famagusta CY
ECN 35.155 33.497 Ercan
# Europe/Kyiv UA
KBP 50.345 30.895 Kyiv|Boryspil;IEV 50.402 30.450 Kyiv|Zhuliany;LWO 49.813 23.956 Lviv;ODS 46.427 30.676 Odesa;HRK 49.925 36.290 Kharkiv;DNK 48.357 35.101 Dnipro
# Europe/Minsk BY
MSQ 53.882 28.031 Minsk
# Europe/Moscow RU
SVO 55.973 37.415 Moscow|Sheremetyevo;DME 55.409 37.906 Moscow|Domodedovo;VKO 55.592 37.262 Moscow|Vnukovo;ZIA 55.553 38.150 Moscow|Zhukovsky;LED 59.800 30.263 St. Petersburg;AER 43.450 39.957 Sochi;KRR 45.035 39.171 Krasnodar;ROV 47.494 39.925 Rostov-on-Don;MRV 44.225 43.082 Mineralnye Vody;KZN 55.606 49.279 Kazan;GOJ 56.230 43.784 Nizhny Novgorod;MMK 68.782 32.751 Murmansk;VOZ 51.814 39.230 Voronezh
# Europe/Kaliningrad RU
KGD 54.890 20.593 Kaliningrad
# Europe/Samara RU
KUF 53.505 50.164 Samara
# Asia/Yekaterinburg RU
SVX 56.743 60.803 Yekaterinburg;PEE 57.915 56.021 Perm;CEK 55.306 61.503 Chelyabinsk;TJM 57.190 65.324 Tyumen;SGC 61.344 73.402 Surgut;UFA 54.557 55.874 Ufa
# Asia/Omsk RU
OMS 54.967 73.311 Omsk
# Asia/Novosibirsk RU
OVB 55.013 82.651 Novosibirsk
# Asia/Krasnoyarsk RU
KJA 56.173 92.493 Krasnoyarsk
# Asia/Irkutsk RU
IKT 52.268 104.389 Irkutsk
# Asia/Yakutsk RU
YKS 62.093 129.771 Yakutsk
# Asia/Vladivostok RU
VVO 43.399 132.148 Vladivostok;KHV 48.528 135.188 Khabarovsk
# Asia/Sakhalin RU
UUS 46.889 142.718 Yuzhno-Sakhalinsk
# Asia/Kamchatka RU
PKC 53.168 158.454 Petropavlovsk-Kamchatsky
# Asia/Tbilisi GE
KUT 42.177 42.483 Kutaisi;BUS 41.610 41.600 Batumi
# Asia/Yerevan AM
LWN 40.750 43.859 Gyumri
# Asia/Baku AZ
GNJ 40.738 46.318 Ganja
# Asia/Jerusalem IL
ETM 29.727 35.014 Eilat;HFA 32.809 35.043 Haifa;SDV 32.115 34.782 Tel Aviv|Sde Dov
# Asia/Amman JO
AQJ 29.612 35.018 Aqaba
# Asia/Damascus SY
DAM 33.411 36.516 Damascus
# Asia/Baghdad IQ
BGW 33.263 44.235 Baghdad;EBL 36.238 43.963 Erbil;BSR 30.549 47.662 Basra;NJF 31.990 44.404 Najaf;ISU 35.561 45.317 Sulaymaniyah
# Asia/Tehran IR
IKA 35.416 51.152 Tehran|Imam Khomeini;THR 35.689 51.313 Tehran|Mehrabad;MHD 36.235 59.641 Mashhad;IFN 32.751 51.862 Isfahan;SYZ 29.539 52.590 Shiraz;TBZ 38.134 46.235 Tabriz;KIH 26.526 53.980 Kish Island
# Asia/Riyadh SA
DMM 26.471 49.798 Dammam;MED 24.553 39.705 Medina;TIF 21.483 40.544 Taif;AHB 18.240 42.657 Abha;TUU 28.365 36.619 Tabuk;ELQ 26.303 43.774 Buraidah;GIZ 16.901 42.586 Jizan;YNB 24.144 38.063 Yanbu;ULH 26.483 38.117 AlUla;NUM 27.927 35.288 Neom;RSI 25.628 37.089 Red Sea
# Asia/Aden YE
SAH 15.476 44.220 Sana'a;ADE 12.830 45.029 Aden
# Asia/Dubai AE
SHJ 25.329 55.517 Sharjah;RKT 25.613 55.939 Ras Al Khaimah;AAN 24.262 55.609 Al Ain;FJR 25.112 56.324 Fujairah
# Asia/Muscat OM
SLL 17.039 54.091 Salalah
# Africa/Cairo EG
SPX 30.110 30.894 Giza;HBE 30.918 29.696 Alexandria;ASW 23.964 32.820 Aswan;RMF 25.557 34.584 Marsa Alam;ABS 22.376 31.612 Abu Simbel;HMB 26.343 31.743 Sohag
# Africa/Tripoli LY
MJI 32.894 13.276 Tripoli;BEN 32.097 20.270 Benghazi
# Africa/Tunis TN
DJE 33.875 10.775 Djerba;NBE 36.076 10.439 Enfidha;MIR 35.758 10.755 Monastir;SFA 34.718 10.691 Sfax
# Africa/Algiers DZ
ALG 36.691 3.215 Algiers;ORN 35.624 -0.621 Oran;CZL 36.276 6.620 Constantine
# Africa/Casablanca MA
AGA 30.325 -9.413 Agadir;TNG 35.727 -5.917 Tangier;RBA 34.052 -6.752 Rabat;ESU 31.397 -9.682 Essaouira;OUD 34.787 -1.924 Oujda;NDR 34.989 -3.028 Nador;OZZ 30.939 -6.909 Ouarzazate
# Africa/Nouakchott MR
NKC 18.310 -15.970 Nouakchott
# Africa/Dakar SN
DKR 14.740 -17.490 Dakar|Yoff
# Africa/Banjul GM
BJL 13.338 -16.652 Banjul
# Africa/Conakry GN
CKY 9.577 -13.612 Conakry
# Africa/Freetown SL
FNA 8.616 -13.195 Freetown
# Africa/Monrovia LR
ROB 6.234 -10.362 Monrovia
# Africa/Abidjan CI
ABJ 5.261 -3.926 Abidjan
# Africa/Bamako ML
BKO 12.534 -7.950 Bamako
# Africa/Ouagadougou BF
OUA 12.353 -1.512 Ouagadougou
# Africa/Niamey NE
NIM 13.482 2.184 Niamey
# Africa/Accra GH
KMS 6.715 -1.591 Kumasi;TML 9.557 -0.863 Tamale
# Africa/Lome TG
LFW 6.166 1.255 Lomé
# Africa/Porto-Novo BJ
COO 6.357 2.384 Cotonou
# Africa/Lagos NG
PHC 5.015 6.950 Port Harcourt;KAN 12.048 8.525 Kano;ENU 6.474 7.562 Enugu
# Africa/Douala CM
DLA 4.006 9.719 Douala;NSI 3.723 11.553 Yaoundé
# Africa/Ndjamena TD
NDJ 12.134 15.034 N'Djamena
# Africa/Malabo GQ
SSG 3.755 8.709 Malabo
# Africa/Libreville GA
LBV 0.459 9.412 Libreville
# Africa/Brazzaville CG
BZV -4.252 15.253 Brazzaville;PNR -4.816 11.887 Pointe-Noire
# Africa/Kinshasa CD
FIH -4.386 15.445 Kinshasa
# Africa/Lubumbashi CD
FBM -11.591 27.531 Lubumbashi;GOM -1.671 29.238 Goma
# Africa/Luanda AO
LAD -8.858 13.231 Luanda
# Africa/Sao_Tome ST
TMS 0.378 6.712 São Tomé
# Atlantic/Cape_Verde CV
SID 16.741 -22.949 Sal;RAI 14.924 -23.493 Praia;BVC 16.137 -22.889 Boa Vista, Cape Verde;VXE 16.833 -25.055 São Vicente
# Africa/Khartoum SD
KRT 15.590 32.553 Khartoum
# Africa/Juba SS
JUB 4.872 31.601 Juba
# Africa/Asmara ER
ASM 15.292 38.911 Asmara
# Africa/Djibouti DJ
JIB 11.547 43.160 Djibouti
# Africa/Mogadishu SO
MGQ 2.014 45.305 Mogadishu;HGA 9.518 44.089 Hargeisa
# Africa/Addis_Ababa ET
LLI 11.975 38.980 Lalibela;GDQ 12.520 37.434 Gondar;BJR 11.608 37.321 Bahir Dar;AXU 14.147 38.773 Axum;DIR 9.625 41.854 Dire Dawa
# Africa/Nairobi KE
WIL -1.322 36.815 Nairobi|Wilson;KIS -0.086 34.729 Kisumu;EDL 0.404 35.239 Eldoret;UKA -4.293 39.571 Diani Beach;MYD -3.229 40.102 Malindi;LAU -2.252 40.913 Lamu;MRE -1.406 35.008 Maasai Mara
# Africa/Kampala UG
EBB 0.042 32.443 Entebbe
# Africa/Bujumbura BI
BJM -3.324 29.319 Bujumbura
# Africa/Dar_es_Salaam TZ
ARK -3.368 36.633 Arusha;MWZ -2.444 32.933 Mwanza;SEU -2.458 34.822 Serengeti;DOD -6.170 35.753 Dodoma
# Africa/Lusaka ZM
LUN -15.331 28.453 Lusaka;LVI -17.822 25.823 Livingstone;NLA -12.998 28.665 Ndola
# Africa/Harare ZW
HRE -17.932 31.093 Harare;VFA -18.096 25.839 Victoria Falls;BUQ -20.017 28.618 Bulawayo
# Africa/Blantyre MW
LLW -13.789 33.781 Lilongwe;BLZ -15.679 34.974 Blantyre
# Africa/Maputo MZ
MPM -25.921 32.573 Maputo;VNX -22.018 35.313 Vilankulo;BEW -19.796 34.908 Beira;POL -12.987 40.522 Pemba;INH -23.876 35.409 Inhambane
# Africa/Gaborone BW
GBE -24.555 25.918 Gaborone;MUB -19.973 23.431 Maun;BBK -17.833 25.162 Kasane
# Africa/Windhoek NA
WVB -22.980 14.645 Walvis Bay;ERS -22.612 17.080 Windhoek|Eros
# Africa/Johannesburg ZA
HLA -25.938 27.926 Johannesburg|Lanseria;PLZ -33.985 25.617 Gqeberha;GRJ -34.006 22.379 George;ELS -33.036 27.826 East London;BFN -29.093 26.302 Bloemfontein;MQP -25.383 31.106 Mbombela;HDS -24.369 31.049 Hoedspruit;SZK -24.961 31.589 Skukuza;KIM -28.803 24.765 Kimberley;UTN -28.399 21.260 Upington;PTG -23.845 29.459 Polokwane;PZB -29.649 30.399 Pietermaritzburg;RCB -28.741 32.092 Richards Bay
# Africa/Maseru LS
MSU -29.462 27.553 Maseru
# Africa/Mbabane SZ
SHO -26.359 31.717 Manzini
# Indian/Antananarivo MG
TNR -18.797 47.479 Antananarivo;NOS -13.312 48.315 Nosy Be
# Indian/Comoro KM
HAH -11.534 43.272 Moroni
# Indian/Mayotte YT
DZA -12.805 45.281 Mayotte
# Indian/Reunion RE
RUN -20.887 55.513 Réunion;ZSE -21.321 55.425 Réunion|Saint-Pierre
# Indian/Mauritius MU
RRG -19.758 63.361 Rodrigues
# Indian/Mahe SC
PRI -4.319 55.691 Praslin
# Atlantic/St_Helena SH
HLE -15.959 -5.646 St. Helena
# Indian/Maldives MV
GAN -0.693 73.156 Gan;HAQ 6.744 73.171 Hanimaadhoo;VAM 3.471 72.836 Maamigili
# Asia/Kolkata IN
IXC 30.673 76.789 Chandigarh;DED 30.190 78.180 Dehradun;IXJ 32.689 74.837 Jammu;DHM 32.165 76.263 Dharamshala;KUU 31.877 77.154 Kullu;SLV 31.082 77.068 Shimla;AGR 27.156 77.961 Agra;GWL 26.293 78.228 Gwalior;BHO 23.287 77.337 Bhopal;IDR 22.722 75.801 Indore;JLR 23.178 80.052 Jabalpur;RPR 21.180 81.739 Raipur;NAG 21.092 79.047 Nagpur;BDQ 22.336 73.226 Vadodara;STV 21.114 72.742 Surat;RAJ 22.309 70.780 Rajkot;HSR 22.366 71.030 Rajkot|Hirasar;BHU 21.752 72.185 Bhavnagar;JGA 22.466 70.013 Jamnagar;BHJ 23.288 69.670 Bhuj;JDH 26.251 73.049 Jodhpur;JSA 26.889 70.865 Jaisalmer;BKB 28.071 73.207 Bikaner;KQH 26.591 74.814 Ajmer;KNU 26.404 80.410 Kanpur;AYJ 26.750 82.155 Ayodhya;IXD 25.440 81.734 Prayagraj;GOP 26.740 83.450 Gorakhpur;PAT 25.591 85.088 Patna;GAY 24.744 84.951 Gaya;IXR 23.314 85.322 Ranchi;IXB 26.681 88.329 Bagdogra;GAU 26.106 91.586 Guwahati;IMF 24.760 93.897 Imphal;IXA 23.887 91.240 Agartala;AJL 23.841 92.620 Aizawl;DIB 27.484 95.017 Dibrugarh;JRH 26.732 94.176 Jorhat;DMU 25.884 93.771 Dimapur;SHL 25.704 91.979 Shillong;IXS 24.913 92.979 Silchar;PYG 27.228 88.587 Gangtok;BBI 20.244 85.818 Bhubaneswar;JRG 21.913 84.050 Jharsuguda;VTZ 17.721 83.224 Visakhapatnam;VGA 16.530 80.797 Vijayawada;RJA 17.110 81.818 Rajahmundry;TIR 13.632 79.543 Tirupati;CJB 11.030 77.043 Coimbatore;IXM 9.834 78.093 Madurai;TRZ 10.765 78.710 Tiruchirappalli;TCR 8.724 78.026 Thoothukudi;PNY 11.969 79.812 Puducherry;SXV 11.783 78.066 Salem;CCJ 11.137 75.955 Kozhikode;CNN 11.918 75.547 Kannur;IXE 12.961 74.890 Mangaluru;MYQ 12.230 76.656 Mysuru;HBX 15.362 75.085 Hubballi;IXG 15.859 74.618 Belagavi;VDY 15.175 76.634 Hampi;KLH 16.665 74.289 Kolhapur;SAG 19.689 74.379 Shirdi;ISK 20.119 73.913 Nashik;IXU 19.863 75.398 Aurangabad;NMI 18.994 73.070 Mumbai|Navi Mumbai;DXN 28.178 77.610 Delhi|Noida;HDO 28.708 77.358 Delhi|Hindon;IXZ 11.641 92.730 Port Blair;AGX 10.824 72.176 Agatti
# Asia/Colombo LK
HRI 6.284 81.124 Hambantota;JAF 9.792 80.070 Jaffna;RML 6.822 79.886 Colombo|Ratmalana
# Asia/Kathmandu NP
LUA 27.687 86.730 Lukla;BWA 27.506 83.416 Bhairahawa;BIR 26.481 87.264 Biratnagar;BHR 27.678 84.429 Bharatpur;JMO 28.780 83.723 Jomsom
# Asia/Dhaka BD
CGP 22.250 91.813 Chittagong;ZYL 24.963 91.867 Sylhet;CXB 21.452 91.964 Cox's Bazar;JSR 23.184 89.161 Jashore
# Asia/Karachi PK
PEW 33.994 71.515 Peshawar;MUX 30.203 71.419 Multan;LYP 31.365 72.995 Faisalabad;SKT 32.536 74.364 Sialkot;UET 30.251 66.938 Quetta;KDU 35.336 75.536 Skardu;GIL 35.919 74.334 Gilgit
# Asia/Kabul AF
KBL 34.566 69.212 Kabul
# Asia/Tashkent UZ
SKD 39.701 66.984 Samarkand;BHK 39.775 64.483 Bukhara;UGC 41.584 60.642 Urgench
# Asia/Ashgabat TM
ASB 37.987 58.361 Ashgabat
# Asia/Dushanbe TJ
DYU 38.543 68.825 Dushanbe
# Asia/Bishkek KG
FRU 43.061 74.478 Bishkek;OSS 40.609 72.793 Osh
# Asia/Almaty KZ
NQZ 51.022 71.467 Astana;CIT 42.364 69.479 Shymkent
# Asia/Aqtau KZ
SCO 43.860 51.092 Aktau
# Asia/Yangon MM
RGN 16.907 96.133 Yangon;MDL 21.702 95.978 Mandalay;NYU 21.179 94.930 Bagan;HEH 20.747 96.792 Inle Lake;NYT 19.624 96.201 Naypyidaw
# Asia/Bangkok TH
CEI 19.952 99.883 Chiang Rai;HDY 6.933 100.393 Hat Yai;UTP 12.680 101.005 Pattaya;URT 9.133 99.136 Surat Thani;NST 8.540 99.945 Nakhon Si Thammarat;TST 7.509 99.617 Trang;KKC 16.467 102.784 Khon Kaen;UTH 17.386 102.788 Udon Thani;UBP 15.251 104.870 Ubon Ratchathani;TDX 12.275 102.319 Trat;LPT 18.271 99.504 Lampang;PHS 16.783 100.279 Phitsanulok;NAW 6.520 101.743 Narathiwat;HGN 19.301 97.976 Mae Hong Son;ROI 16.117 103.774 Roi Et;BFV 15.230 103.253 Buriram
# Asia/Ho_Chi_Minh VN
HPH 20.819 106.725 Hai Phong;VDO 21.118 107.414 Ha Long Bay;HUI 16.402 107.703 Hue;DLI 11.750 108.367 Da Lat;VCA 10.085 105.712 Can Tho;UIH 13.955 109.042 Quy Nhon;VII 18.737 105.671 Vinh;THD 19.902 105.468 Thanh Hoa;VDH 17.515 106.591 Dong Hoi;PXU 14.005 108.017 Pleiku;BMV 12.668 108.120 Buon Ma Thuot;VCS 8.732 106.633 Con Dao;DIN 21.397 103.008 Dien Bien Phu;TBB 13.050 109.334 Tuy Hoa;VCL 15.403 108.706 Chu Lai
# Asia/Phnom_Penh KH
PNH 11.547 104.844 Phnom Penh|Pochentong;REP 13.411 103.813 Siem Reap|Old airport;KOS 10.580 103.637 Sihanoukville
# Asia/Vientiane LA
PKZ 15.132 105.781 Pakse;ZVK 16.557 104.760 Savannakhet;LXG 20.967 101.400 Luang Namtha
# Asia/Singapore SG
XSP 1.417 103.868 Singapore|Seletar
# Asia/Kuala_Lumpur MY
SZB 3.131 101.549 Kuala Lumpur|Subang;JHB 1.641 103.670 Johor Bahru;KBR 6.167 102.293 Kota Bharu;TGG 5.383 103.103 Kuala Terengganu;KUA 3.775 103.209 Kuantan;IPH 4.568 101.092 Ipoh;AOR 6.190 100.398 Alor Setar;MKZ 2.263 102.252 Malacca;TOD 2.818 104.160 Tioman
# Asia/Kuching MY
MYY 4.322 113.987 Miri;SDK 5.901 118.059 Sandakan;TWU 4.320 118.128 Tawau;SBW 2.262 111.985 Sibu;BTU 3.124 113.020 Bintulu;LBU 5.301 115.250 Labuan;MZV 4.048 114.805 Mulu
# Asia/Brunei BN
BWN 4.944 114.928 Bandar Seri Begawan
# Asia/Jakarta ID
HLP -6.267 106.891 Jakarta|Halim;KJT -6.649 108.167 Majalengka;BDO -6.901 107.576 Bandung;JOG -7.788 110.432 Yogyakarta|Adisucipto;SOC -7.516 110.757 Solo;SRG -6.971 110.374 Semarang;MLG -7.927 112.715 Malang;BWX -8.310 114.340 Banyuwangi;KNO 3.642 98.885 Medan;MES 3.558 98.672 Medan|Polonia;PLM -2.898 104.700 Palembang;PDG -0.787 100.281 Padang;PKU 0.461 101.445 Pekanbaru;BTH 1.121 104.119 Batam;TNJ 0.923 104.532 Tanjung Pinang;BTJ 5.523 95.420 Banda Aceh;TKG -5.243 105.176 Bandar Lampung;PGK -2.162 106.139 Pangkal Pinang;TJQ -2.746 107.755 Belitung;DTB 2.260 98.991 Lake Toba;PNK -0.151 109.404 Pontianak
# Asia/Makassar ID
UPG -5.062 119.554 Makassar;MDC 1.549 124.926 Manado;BPN -1.268 116.894 Balikpapan;BDJ -3.442 114.763 Banjarmasin;KOE -10.172 123.671 Kupang;AAP -0.374 117.250 Samarinda;ENE -8.849 121.661 Ende;MOF -8.641 122.237 Maumere;TMC -9.410 119.245 Sumba;PLW -0.919 119.910 Palu
# Asia/Jayapura ID
DJJ -2.577 140.516 Jayapura;SOQ -0.891 131.287 Sorong;AMQ -3.710 128.089 Ambon;TIM -4.528 136.887 Timika;MKQ -8.520 140.418 Merauke;TTE 0.831 127.381 Ternate
# Asia/Dili TL
DIL -8.546 125.526 Dili
# Asia/Manila PH
DVO 7.125 125.646 Davao;ILO 10.833 122.493 Iloilo;BCD 10.776 123.015 Bacolod;KLO 11.679 122.376 Kalibo;TAG 9.573 123.770 Bohol;IAO 9.859 126.014 Siargao;CGY 8.612 124.456 Cagayan de Oro;TAC 11.228 125.028 Tacloban;DGT 9.334 123.300 Dumaguete;USU 12.121 120.100 Coron;ENI 11.203 119.416 El Nido;LGP 13.112 123.677 Legazpi;ZAM 6.922 122.060 Zamboanga;GES 6.058 125.096 General Santos;LAO 18.178 120.532 Laoag;TUG 17.643 121.733 Tuguegarao;BXU 8.951 125.479 Butuan
# Asia/Taipei TW
RMQ 24.265 120.621 Taichung;TNN 22.950 120.206 Tainan;HUN 24.023 121.618 Hualien;TTT 22.755 121.102 Taitung;KNH 24.428 118.359 Kinmen;MZG 23.569 119.628 Penghu;LZN 26.160 119.958 Matsu
# Asia/Shanghai CN
TAO 36.362 120.088 Qingdao;TNA 36.857 117.216 Jinan;YNT 37.660 120.987 Yantai;WEH 37.187 122.229 Weihai;TSN 39.124 117.346 Tianjin;SJW 38.281 114.697 Shijiazhuang;TYN 37.747 112.628 Taiyuan;DAT 40.060 113.482 Datong;HET 40.851 111.824 Hohhot;HLD 49.205 119.825 Hailar;DLC 38.966 121.539 Dalian;SHE 41.640 123.484 Shenyang;CGQ 43.996 125.685 Changchun;HRB 45.623 126.250 Harbin;CGO 34.520 113.841 Zhengzhou;LYA 34.741 112.388 Luoyang;WUH 30.784 114.208 Wuhan;YIH 30.556 111.480 Yichang;CSX 28.189 113.220 Changsha;DYG 29.103 110.443 Zhangjiajie;HFE 31.988 116.977 Hefei;TXN 29.733 118.256 Huangshan;WUX 31.494 120.429 Wuxi;CZX 31.920 119.779 Changzhou;NTG 32.071 120.976 Nantong;YTY 32.563 119.718 Yangzhou;XUZ 34.059 117.555 Xuzhou;NGB 29.827 121.462 Ningbo;WNZ 27.912 120.852 Wenzhou;YIW 29.345 120.032 Yiwu;HSN 29.934 122.362 Zhoushan;FOC 25.935 119.663 Fuzhou;JJN 24.796 118.590 Quanzhou;WUS 27.702 118.001 Wuyishan;KHN 28.865 115.900 Nanchang;JDZ 29.339 117.176 Jingdezhen;SWA 23.552 116.503 Jieyang;ZUH 22.006 113.376 Zhuhai;HUZ 23.050 114.600 Huizhou;FUO 23.083 113.070 Foshan;ZHA 21.481 110.590 Zhanjiang;NNG 22.608 108.172 Nanning;KWL 25.218 110.039 Guilin;BHY 21.539 109.294 Beihai;LZH 24.207 109.391 Liuzhou;HAK 19.935 110.459 Haikou;BAR 19.138 110.455 Boao;KWE 26.539 106.801 Guiyang;ZYI 27.810 107.246 Zunyi;LJG 26.680 100.246 Lijiang;DLU 25.649 100.319 Dali;DIG 27.794 99.677 Shangri-La;JHG 21.974 100.760 Xishuangbanna;TCZ 24.938 98.486 Tengchong;JZH 32.853 103.682 Jiuzhaigou;MIG 31.428 104.741 Mianyang;LXA 29.298 90.912 Lhasa;LHW 36.515 103.620 Lanzhou;DNH 40.161 94.809 Dunhuang;JGN 39.857 98.341 Jiayuguan;XNN 36.528 102.040 Xining;INC 38.322 106.393 Yinchuan;ENY 36.637 109.554 Yan'an;UYN 38.360 109.591 Yulin
# Asia/Urumqi CN
URC 43.907 87.474 Ürümqi;KHG 39.543 76.020 Kashgar;YIN 43.956 81.330 Yining
# Asia/Seoul KR
TAE 35.894 128.659 Daegu;CJJ 36.717 127.499 Cheongju;KWJ 35.126 126.809 Gwangju;MWX 34.991 126.383 Muan;RSU 34.842 127.617 Yeosu;USN 35.594 129.352 Ulsan;YNY 38.061 128.669 Yangyang;KPO 35.988 129.420 Pohang;KUV 35.904 126.616 Gunsan;WJU 37.438 127.960 Wonju
# Asia/Pyongyang KP
FNJ 39.224 125.670 Pyongyang
# Asia/Tokyo JP
IBR 36.181 140.415 Ibaraki;FSZ 34.796 138.189 Shizuoka;NKM 35.255 136.924 Nagoya|Komaki;TOY 36.648 137.187 Toyama;NTQ 37.293 136.962 Noto;MMJ 36.167 137.923 Matsumoto;KIJ 37.956 139.121 Niigata;FKS 37.227 140.431 Fukushima;GAJ 38.412 140.371 Yamagata;SYO 38.812 139.787 Shonai;HNA 39.429 141.135 Hanamaki;AXT 39.616 140.219 Akita;ONJ 40.192 140.371 Odate-Noshiro;AOJ 40.735 140.691 Aomori;MSJ 40.703 141.368 Misawa;AKJ 43.671 142.447 Asahikawa;OBO 42.733 143.217 Obihiro;KUH 43.041 144.193 Kushiro;MMB 43.881 144.164 Memanbetsu;SHB 43.577 144.960 Nakashibetsu;WKJ 45.404 141.801 Wakkanai;MBE 44.304 143.404 Monbetsu;RIS 45.242 141.186 Rishiri;OKD 43.117 141.381 Sapporo|Okadama;OKJ 34.757 133.855 Okayama;UBJ 33.930 131.279 Yamaguchi;IWK 34.144 132.236 Iwakuni;IWJ 34.676 131.790 Iwami;IZO 35.414 132.890 Izumo;YGJ 35.492 133.236 Yonago;TTJ 35.530 134.167 Tottori;TJH 35.513 134.787 Toyooka;SHM 33.662 135.364 Nanki-Shirahama;TKS 34.133 134.607 Tokushima;KCZ 33.546 133.669 Kochi, Japan;KKJ 33.846 131.035 Kitakyushu;HSG 33.150 130.302 Saga;OIT 33.479 131.737 Oita;KMI 31.877 131.449 Miyazaki;KUM 30.386 130.659 Yakushima;TNE 30.605 130.991 Tanegashima;ASJ 28.431 129.713 Amami;TSJ 34.285 129.331 Tsushima;IKI 33.749 129.785 Iki;FUJ 32.666 128.833 Goto;MMY 24.783 125.295 Miyakojima;SHI 24.827 125.145 Shimojishima;OGN 24.467 122.978 Yonaguni;UEO 26.363 126.714 Kumejima;MMD 25.847 131.263 Minamidaito;HAC 33.115 139.786 Hachijojima;OIM 34.782 139.360 Oshima
# Asia/Ulaanbaatar MN
ULN 47.843 106.767 Ulaanbaatar|Buyant-Ukhaa
# Pacific/Saipan MP
SPN 15.119 145.729 Saipan;ROP 14.174 145.243 Rota
# Pacific/Palau PW
ROR 7.367 134.544 Palau
# Pacific/Pohnpei FM
PNI 6.985 158.209 Pohnpei;KSA 5.357 162.958 Kosrae
# Pacific/Chuuk FM
TKK 7.462 151.843 Chuuk;YAP 9.499 138.083 Yap
# Pacific/Majuro MH
MAJ 7.065 171.272 Majuro;KWA 8.720 167.732 Kwajalein
# Pacific/Tarawa KI
TRW 1.382 173.147 Tarawa
# Pacific/Kiritimati KI
CXI 1.986 -157.350 Kiritimati
# Pacific/Nauru NR
INU -0.547 166.919 Nauru
# Pacific/Port_Moresby PG
POM -9.443 147.220 Port Moresby;LAE -6.570 146.726 Lae
# Pacific/Guadalcanal SB
HIR -9.428 160.055 Honiara
# Pacific/Efate VU
VLI -17.699 168.320 Port Vila;SON -15.505 167.220 Espiritu Santo
# Pacific/Noumea NC
NOU -22.015 166.213 Nouméa;GEA -22.258 166.473 Nouméa|Magenta
# Pacific/Fiji FJ
SUV -18.043 178.559 Suva
# Pacific/Funafuti TV
FUN -8.525 179.196 Funafuti
# Pacific/Wallis WF
WLS -13.238 -176.199 Wallis
# Pacific/Tongatapu TO
TBU -21.241 -175.150 Nuku'alofa;VAV -18.585 -173.962 Vava'u
# Pacific/Apia WS
APW -13.830 -172.008 Apia
# Pacific/Pago_Pago AS
PPG -14.331 -170.710 Pago Pago
# Pacific/Niue NU
IUE -19.080 -169.926 Niue
# Pacific/Rarotonga CK
RAR -21.203 -159.806 Rarotonga;AIT -18.831 -159.764 Aitutaki
# Pacific/Tahiti PF
MOZ -17.490 -149.762 Moorea;RFP -16.723 -151.466 Raiatea;HUH -16.687 -151.022 Huahine;RGI -14.954 -147.661 Rangiroa;FAV -16.054 -145.657 Fakarava;TIH -15.120 -148.231 Tikehau
# Pacific/Marquesas PF
NHV -8.796 -140.229 Nuku Hiva
# Pacific/Norfolk NF
NLK -29.041 167.938 Norfolk Island
# Australia/Lord_Howe AU
LDH -31.538 159.077 Lord Howe Island
# Australia/Sydney AU
WSI -33.888 150.715 Sydney|Western Sydney;NTL -32.796 151.834 Newcastle, Australia;BNK -28.834 153.562 Ballina;CFS -30.321 153.116 Coffs Harbour;PQQ -31.436 152.863 Port Macquarie;TMW -31.084 150.847 Tamworth;ARM -30.528 151.617 Armidale;DBO -32.217 148.575 Dubbo;WGA -35.165 147.466 Wagga Wagga;ABX -36.068 146.958 Albury;OAG -33.382 149.133 Orange;MIM -36.908 149.901 Merimbula
# Australia/Broken_Hill AU
BHQ -32.001 141.472 Broken Hill
# Australia/Melbourne AU
MQL -34.229 142.086 Mildura;MEB -37.728 144.902 Melbourne|Essendon
# Australia/Brisbane AU
MCY -26.603 153.091 Sunshine Coast;TSV -19.253 146.765 Townsville;MKY -21.172 149.180 Mackay;ROK -23.382 150.475 Rockhampton;PPP -20.495 148.552 Proserpine;HVB -25.319 152.880 Hervey Bay;BDB -24.904 152.319 Bundaberg;GLT -23.870 151.223 Gladstone;EMD -23.567 148.179 Emerald;ISA -20.664 139.489 Mount Isa;WTB -27.558 151.793 Toowoomba;WEI -12.679 141.925 Weipa;LRE -23.434 144.280 Longreach;HID -10.586 142.290 Horn Island
# Australia/Adelaide AU
KGC -35.714 137.521 Kangaroo Island;PLO -34.605 135.880 Port Lincoln;MGB -37.746 140.785 Mount Gambier;CPD -29.040 134.721 Coober Pedy
# Australia/Darwin AU
ASP -23.807 133.902 Alice Springs;KTR -14.521 132.378 Katherine;GOV -12.269 136.818 Nhulunbuy
# Australia/Perth AU
BME -17.945 122.232 Broome;KTA -20.712 116.773 Karratha;PHE -20.378 118.626 Port Hedland;KNX -15.778 128.708 Kununurra;LEA -22.236 114.089 Exmouth;GET -28.796 114.707 Geraldton;KGI -30.789 121.462 Kalgoorlie;ALH -34.943 117.809 Albany, Australia;BQB -33.687 115.402 Busselton;ZNE -23.418 119.803 Newman
# Indian/Christmas CX
XCH -10.451 105.690 Christmas Island
# Indian/Cocos CC
CCK -12.188 96.834 Cocos Islands
# Australia/Hobart AU
LST -41.545 147.214 Launceston;DPO -41.170 146.430 Devonport;BWT -40.999 145.731 Burnie;KNS -39.878 143.878 King Island;FLS -40.092 147.993 Flinders Island
# Pacific/Auckland NZ
DUD -45.928 170.198 Dunedin;ROT -38.109 176.317 Rotorua;TRG -37.672 176.196 Tauranga;NSN -41.298 173.221 Nelson;NPE -39.466 176.870 Napier;NPL -39.009 174.179 New Plymouth;PMR -40.321 175.617 Palmerston North;HLZ -37.867 175.332 Hamilton;IVC -46.412 168.313 Invercargill;TUO -38.740 176.084 Taupō;BHE -41.518 173.870 Blenheim;GIS -38.663 177.978 Gisborne;WKA -44.722 169.246 Wānaka;WHK -37.921 176.914 Whakatāne;KKE -35.263 173.912 Kerikeri;WRE -35.768 174.365 Whangārei;HKK -42.714 170.985 Hokitika;TIU -44.303 171.225 Timaru;PPQ -40.905 174.989 Paraparaumu;MFN -44.673 167.923 Milford Sound;WAG -39.962 175.025 Whanganui
# Pacific/Chatham NZ
CHT -43.810 -176.457 Chatham Islands
# Antarctica/McMurdo AQ
NZF -77.941 166.500 McMurdo
"""
