// Read-only staff projection of the saved selection. Never expose proof, tokens,
// supplier costs, arbitrary generator trace or passenger documents here.
const text = (v, max = 220) => typeof v === 'string' ? v.trim().slice(0, max) : '';
const number = v => typeof v === 'number' && Number.isFinite(v) && v >= 0 ? v : null;
const array = v => Array.isArray(v) ? v : [];
const pick = (v, keys) => Object.fromEntries(keys.map(k => [k, text(v?.[k])]).filter(([,v])=>v));
const image = v => /^https:\/\//i.test(text(v,700)) ? text(v,700) : null;
const field = (label, value) => value === null || value === undefined || value === '' ? null : {label, value:String(value)};
const fields = (...items) => items.filter(Boolean);
const lines = (report, codes) => array(report?.client?.components).filter(x=>codes.includes(x.code) && number(x.amountUsd)!==null).map(x=>({label:text(x.label),amountUsd:x.amountUsd}));
// Only display data, separate from the verified booking scope. No provider secrets.
export function savedDisplayDetails(trace) {
  const flight = f => f && typeof f === 'object' ? {...pick(f,['airline','flightNumbers','origin','destination','departureAt','arrivalAt','source']),segments:array(f.segments).slice(0,12).map(s=>pick(s,['airline','flightNumber','origin','destination','departureAt','arrivalAt','cabin','aircraft','originTerminal','destinationTerminal']))} : null;
  const hotel = h => h && typeof h === 'object' ? pick(h,['hotelId','roomId','roomName','roomCategory']) : null;
  return {outbound:flight(trace?.outbound),inbound:flight(trace?.inbound),makkah:hotel(trace?.makkahHotel),madinah:hotel(trace?.madinahHotel),rooms:array(trace?.nuiteeRooms).slice(0,40).map(r=>({...pick(r,['id','city','hotelId','roomId']),meals:r?.meals && typeof r.meals==='object'?['breakfast','lunch','dinner'].filter(k=>r.meals[k]===true):null}))};
}
export function staffTripDetails(snapshot, report, display = {}) {
  const b=snapshot||{}, d=b.selectionDetails||{}, f=d.flight||{}, t=b.input?.travelers||{}, manual=b.manualDetails||{}, scope=b.bookingScope||{}, custom=b.customization||{}, cards=[];
  const services=new Set(array(b.includedServices));
  const add=(id,title,subtitle,fs,prices=[],extra={})=>cards.push({id,title,subtitle:text(subtitle),fields:fs,prices,...extra});
  for(const [id,prefix,traceKey,title,origin,destination,date] of [
    ['outbound','outbound','outbound','Авиабилет туда',b.route?.originCode,b.route?.outboundDestination,b.input?.startDate],
    ['inbound','return','inbound','Авиабилет обратно',b.route?.returnOrigin,b.route?.originCode,b.input?.endDate]]) {
    const from=text(f[prefix+'Origin']||origin),to=text(f[prefix+'Destination']||destination),day=text(f[prefix+'Date']||date);
    if(!from&&!to&&!day)continue;
    const tr=display?.[traceKey]||{}, legs=array(manual[traceKey]).map(l=>({airline:text(l.airline),flightNumber:text(l.number),origin:text(l.origin),destination:text(l.destination),departureAt:text(l.departure),arrivalAt:text(l.arrival)}));
    const segments=legs.length?legs:array(tr.segments);
    const stops=number(f[prefix+'Stops']);
    const codes=id==='outbound'?['flight_outbound']:['flight_inbound'];
    add(id,title,tr.airline||legs[0]?.airline||f.airline||b.flight,fields(field('Дата',day),field('Пересадки',stops),field('Продолжительность',f[prefix+'Duration']),field('Номер рейса',tr.flightNumbers),field('Источник выбора',tr.source),field('Авиакомпания',!tr.airline&&!legs.length&&f.airline?'Общее значение для пакета':null)),lines(report,codes),{imageURL:image(f.logoUrl),route:{origin:from,destination:to,departure:text(f[prefix+'DepartureTime']),arrival:text(f[prefix+'ArrivalTime'])},segments});
  }
  const roundtrip=lines(report,['flight_roundtrip']);
  if(roundtrip.length)add('roundtrip','Стоимость перелёта туда-обратно','Общая цена, без искусственного разделения по направлениям',[],roundtrip);
  for(const [city,key,title,priceCode] of [['makkah','makkahHotel','Отель в Мекке','makkah_hotel'],['madinah','madinahHotel','Отель в Медине','madinah_hotel']]) {
    const h=d[key], name=b.hotelNames?.[city]||h?.name;
    if(!name)continue;
    const room=manual[city]||{}, tr=display?.[city]||{}, matched=array(scope.rooms).filter(r=>r.hotelId&&r.hotelId===h?.id);
    const fs=fields(field('Название в выборе',h?.name&&h.name!==name?h.name:null),field('Заезд',h?.checkIn||b.stay?.[city+'CheckIn']),field('Выезд',h?.checkOut||b.stay?.[city+'CheckOut']),field('Ночей',number(b.stay?.[city+'Nights'])),field('Категория',number(h?.stars)===null?null:`${h.stars} ★`),field('Рейтинг',number(h?.rating)),field('Расстояние, м',number(h?.distanceMeters)),field('Номеров',number(room.rooms)??(matched.length||number(t.rooms))),field('Тип номера',room.room||tr.roomName),field('Категория номера',tr.roomCategory),field('Питание',room.meals),field('ID номера',scope[city+'Room']||tr.roomId));
    for(const [i,r] of matched.entries()) {
      const saved=array(display?.rooms).find(x=>x.id===r.id&&x.hotelId===r.hotelId&&x.roomId===r.roomId);
      const board=Array.isArray(saved?.meals)?saved.meals.map(k=>({breakfast:'Завтрак',lunch:'Обед',dinner:'Ужин'})[k]).filter(Boolean).join(' + ')||'Без питания':null;
      fs.push(...fields(field(`Номер ${i+1} · ID`,r.roomId),field('Взрослые',number(r.adults)),field('Дети',Array.isArray(r.children)?r.children.length:null),field('Питание номера',board)));
    }
    add(city,title,name,fs,lines(report,[priceCode]),{imageURL:image(h?.imageUrl)});
  }
  const service=(id,title,flag,codes,fs=[])=>{const prices=lines(report,codes);if(flag||prices.length)add(id,title,prices.map(x=>x.label).filter(Boolean).join(' · '),fs,prices);};
  service('transfer','Трансфер',services.has('transfer'),['transfers','vip_transfer_upgrade'],fields(field('Автомобиль',manual.vehicle),field('Встреча',manual.pickup)));
  service('visa','Визы',services.has('visa'),['visa'],fields(field('Паломников',number(t.adults)!==null&&number(t.children)!==null&&number(t.infants)!==null?t.adults+t.children+t.infants:null)));
  service('guide','Сопровождение',services.has('accompaniment')||custom.accompaniment,['accompaniment'],fields(field('Место встречи',custom.accompaniment?(custom.guideMeetingPoint==='airport'?'Аэропорт':custom.guideMeetingPoint==='hotel'?'Отель':null):null),field('ID выбранного гида',custom.preferredGuideID)));
  service('ziyarat_makkah','Зиярат в Мекке',services.has('ziyaratMakkah')||custom.ziyaratMakkah,['ziyarat_makkah']);
  service('ziyarat_madinah','Зиярат в Медине',services.has('ziyaratMadinah')||custom.ziyaratMadinah,['ziyarat_madinah']);
  service('ziyarat','Зияраты',false,['ziyarat']);
  service('meals','Питание',services.has('meals')||custom.meals,['meals','makkah_meals','madinah_meals']);
  service('esim','eSIM',services.has('esim')||custom.esim,['esim']);
  service('train','Haramain',services.has('haramainTrain'),['haramain_train_addon','haramain_train']);
  service('care','Поддержка',services.has('care'),['care']);
  const known=new Set(['flight_outbound','flight_inbound','flight_roundtrip','makkah_hotel','madinah_hotel','transfers','vip_transfer_upgrade','visa','accompaniment','ziyarat_makkah','ziyarat_madinah','ziyarat','meals','makkah_meals','madinah_meals','esim','haramain_train_addon','haramain_train','care']);
  for(const p of array(report?.client?.components)) if(!known.has(p.code)&&number(p.amountUsd)!==null) add('other_'+text(p.code),text(p.label)||'Дополнительная услуга','',[],[{label:text(p.label),amountUsd:p.amountUsd}]);
  return {cards, adults:number(t.adults),children:number(t.children),infants:number(t.infants),rooms:number(t.rooms),nights:number(b.stay?.totalNights),perPilgrimUsd:number(b.perPilgrimUsd)};
}
