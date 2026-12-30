-- Hex Repeat. Штатные инструменты редактируют исходный слой.
-- Шесть копий хранятся в отдельном заблокированном служебном слое.
local Hex = { version="1.16" }

local function alive(sprite)
  if not sprite then return false end
  local ok, valid = pcall(function() return sprite.isValid end)
  return ok and valid == true
end

-- Читаем только старые документы 1.3, в которых точный контур не сохранялся.
local function legacyHexMask(cell,sprite)
  local b=Rectangle(cell)
  assert(b.width>0 and b.height>0 and b.width*b.height<=1048576,
    "Размер ячейки должен быть положительным, область — не больше 1048576 пикселей.")
  assert(b.x>=0 and b.y>=0 and b.x+b.width<=sprite.width and b.y+b.height<=sprite.height,
    "Прямоугольник ячейки должен находиться внутри холста.")
  local shape,rows=Selection(),{}
  for y=0,b.height-1 do
    -- Рассчитываем скос по центру строки пикселей, без шаблона фиксированного размера.
    local edge=math.min(y+0.5,b.height-y-0.5)
    local inset=math.max(0,math.ceil(b.width/2*(1-edge/(b.height/4))))
    inset=math.min(inset,math.floor((b.width-1)/2))
    local row={}
    for x=inset,b.width-inset-1 do row[#row+1]=x end
    rows[y+1]=row
    shape:add(Rectangle(b.x+inset,b.y+y,b.width-2*inset,1))
  end
  return {selection=shape,bounds=b,rows=rows}
end

function Hex.sizeGeometry(cell,overlap)
  assert(type(overlap)=="number" and overlap==math.floor(overlap) and overlap>=0 and overlap<=7,
    "Наложение по вертикали должно быть целым числом от 0 до 7 пикселей.")
  assert(overlap<cell.height,"Наложение должно быть меньше высоты ячейки.")
  return Hex.geometry(cell.width,math.floor(cell.width/2+0.5),cell.height-overlap)
end

-- Подбираем стык по наружному контуру, не изменяя ни одного пикселя маски.
function Hex.defaultOverlap(mask)
  local b=mask.bounds
  local rowX=math.floor(b.width/2+0.5)
  local tops,bottoms={},{}
  for y,row in ipairs(mask.rows) do
    for _,x in ipairs(row) do
      tops[x]=tops[x] or y-1
      bottoms[x]=y-1
    end
  end
  -- Для обеих диагоналей ищем наибольший шаг Y без пустой строки между контурами.
  local rowY=b.height
  for x=0,b.width-rowX-1 do
    if tops[x] and tops[x+rowX] then
      rowY=math.min(rowY,bottoms[x]-tops[x+rowX]+1,bottoms[x+rowX]-tops[x]+1)
    end
  end
  return math.max(0,math.min(7,b.height-1,b.height-rowY))
end

-- Сохраняем точные пиксели выделения, не восстанавливая геометрию по размерам.
function Hex.mask(selection, sprite)
  assert(not selection.isEmpty, "Выдели точную форму одного гекса.")
  local bounds = selection.bounds
  assert(bounds.width*bounds.height<=1048576,
    "Маска слишком велика для этого режима. Выдели область одного тайла.")
  assert(bounds.x >= 0 and bounds.y >= 0
    and bounds.x + bounds.width <= sprite.width
    and bounds.y + bounds.height <= sprite.height,
    "Выделение должно находиться внутри холста.")
  local copy, rows = Selection(), {}
  copy:add(selection)
  for y = 0, bounds.height - 1 do
    rows[y + 1] = {}
    for x = 0, bounds.width - 1 do
      if copy:contains(bounds.x + x, bounds.y + y) then
        rows[y + 1][#rows[y + 1] + 1] = x
      end
    end
  end
  return { selection=copy, bounds=Rectangle(bounds), rows=rows }
end

-- Восстанавливаем пользовательские пиксели контура, включая вырезы и отверстия.
local function storedMask(data,cell,sprite)
  if not data.rows then return legacyHexMask(cell,sprite) end
  local shape=Selection()
  for y=1,#data.rows do
    local row=data.rows[y]
    for i=1,#row do shape:add(Rectangle(cell.x+row[i],cell.y+y-1,1,1)) end
  end
  return Hex.mask(shape,sprite)
end

-- Выбираем палитру текущего кадра, не меняя палитру документа.
local function framePalette(sprite, frameNumber)
  local selected, selectedFrame = sprite.palettes[1], -1
  for i = 1, #sprite.palettes do
    local palette = sprite.palettes[i]
    local number = palette.frame.frameNumber
    if number <= frameNumber and number >= selectedFrame then
      selected, selectedFrame = palette, number
    end
  end
  return selected
end

-- Преобразуем только изображение просмотра в RGBA. Исходные индексы сохраняются.
function Hex.capture(sprite, layer, frameNumber, mask)
  local bounds = mask.bounds
  local result = Image(bounds.width, bounds.height, ColorMode.RGB)
  local cel = layer:cel(frameNumber)
  if not cel then return result end
  local source, position = cel.image, cel.position
  local colors
  if source.colorMode == ColorMode.INDEXED then
    colors = {}
    local palette = framePalette(sprite, frameNumber)
    for index = 0, #palette - 1 do
      local c = palette:getColor(index)
      local alpha = c.alpha
      if index == sprite.transparentColor and not layer.isBackground then alpha = 0 end
      if layer.isBackground then alpha = 255 end
      colors[index] = app.pixelColor.rgba(c.red, c.green, c.blue, alpha)
    end
  end
  for y, row in ipairs(mask.rows) do
    local iy = bounds.y + y - 1 - position.y
    if iy >= 0 and iy < source.height then
      for _, x in ipairs(row) do
        local ix = bounds.x + x - position.x
        if ix >= 0 and ix < source.width then
          local pixel = source:getPixel(ix, iy)
          if colors then
            assert(colors[pixel] ~= nil, "В рисунке есть индекс вне палитры.")
            pixel = colors[pixel]
          end
          result:drawPixel(x, y - 1, pixel)
        end
      end
    end
  end
  return result
end

-- Проверяем числа до расчёта координат, ошибку можно исправить без закрытия панели.
function Hex.geometry(stepX, rowX, rowY)
  local numbers = { stepX, rowX, rowY }
  for i = 1, 3 do
    local number = numbers[i]
    assert(type(number) == "number" and number == number
      and number == math.floor(number) and math.abs(number) <= 8192,
      "Смещения должны быть целыми числами от −8192 до 8192.")
  end
  assert(stepX > 0 and rowY > 0, "Шаг X и шаг ряда Y должны быть больше нуля.")
  return { stepX=stepX, rowX=rowX, rowY=rowY }
end

-- Извлекаем индексы или RGBA без преобразования палитры исходного документа.
function Hex.captureNative(sprite, layer, frameNumber, mask)
  local spec = ImageSpec{width=mask.bounds.width, height=mask.bounds.height,
    colorMode=sprite.colorMode, transparentColor=sprite.transparentColor}
  local image = Image(spec)
  image:clear(sprite.colorMode == ColorMode.INDEXED and sprite.transparentColor or 0)
  local cel = layer:cel(frameNumber)
  if not cel then return image end
  for y, row in ipairs(mask.rows) do
    local iy = mask.bounds.y + y - 1 - cel.position.y
    if iy >= 0 and iy < cel.image.height then
      for _, x in ipairs(row) do
        local ix = mask.bounds.x + x - cel.position.x
        if ix >= 0 and ix < cel.image.width then
          image:drawPixel(x,y-1,cel.image:getPixel(ix,iy))
        end
      end
    end
  end
  return image
end

local marker = "HexRepeat/1\n"
local function metadata(layer)
  local data = layer.data
  if data:sub(1,#marker) ~= marker then return nil end
  local ok, value = pcall(json.decode,data:sub(#marker+1))
  if ok and (type(value)=="table" or type(value)=="userdata") then return value end
end

-- Ищем только собственный слой копий, пользовательские слои не переиспользуются.
local function findCopies(parent, source)
  for _, layer in ipairs(parent.layers) do
    if layer.isGroup then
      local copies,data=findCopies(layer,source)
      if copies then return copies,data end
    else
      local data=metadata(layer)
      if data and data.source==tostring(source.uuid) then return layer,data end
    end
  end
end

local function movedMask(mask, dx, dy)
  mask.selection.origin=Point(mask.bounds.x+dx,mask.bounds.y+dy)
  mask.bounds=Rectangle(mask.bounds.x+dx,mask.bounds.y+dy,mask.bounds.width,mask.bounds.height)
end

-- Границы всего первого круга, без фиксированного размера экрана.
function Hex.footprint(mask, geometry)
  local x=math.max(geometry.stepX,math.abs(geometry.rowX))
  return Rectangle(mask.bounds.x-x,mask.bounds.y-geometry.rowY,
    mask.bounds.width+2*x,mask.bounds.height+2*geometry.rowY)
end

local function transparentImage(sprite, width, height)
  local image=Image(ImageSpec{width=width,height=height,colorMode=sprite.colorMode,
    transparentColor=sprite.transparentColor})
  image:clear(sprite.colorMode==ColorMode.INDEXED and sprite.transparentColor or 0)
  return image
end

-- Порядок соседей совпадает со схемой панели, центр в этот список не входит.
local function offsets(g)
  return {{-g.rowX,-g.rowY},{g.rowX,-g.rowY},{-g.stepX,0},
    {g.stepX,0},{-g.rowX,g.rowY},{g.rowX,g.rowY}}
end

local function neighborMask(mask, p)
  local selection=Selection()
  selection:add(mask.selection)
  local result={selection=selection,bounds=Rectangle(mask.bounds),rows=mask.rows}
  movedMask(result,p[1],p[2])
  return result
end

local gridMarker="HexRepeatGrid/1\n"
local solidGridMarker="HexRepeatGridStyle/1\nsolid"

-- Служебная сетка находится отдельно от рисунка и не участвует в обычном экспорте.
local function findGrid(sprite,source)
  for _,layer in ipairs(sprite.layers) do
    if layer.isReference and layer.data==gridMarker..tostring(source.uuid) then return layer end
  end
end

-- Обводим точные края каждой маски, включая внутренние границы объединённого выделения.
function Hex.gridImage(mask,geometry,sprite,frameNumber,solid)
  local area=Hex.footprint(mask,geometry)
  local image=transparentImage(sprite,area.width,area.height)
  local dark,light=app.pixelColor.rgba(0,0,0,255),app.pixelColor.rgba(255,255,255,255)
  if sprite.colorMode==ColorMode.INDEXED then
    -- Выбираем контрастные существующие индексы, исключая прозрачный цвет.
    local palette=framePalette(sprite,frameNumber)
    local darkest,lightest=math.huge,-math.huge
    dark,light=nil,nil
    for index=0,#palette-1 do
      local color=palette:getColor(index)
      if index~=sprite.transparentColor and color.alpha>0 then
        -- Сравниваем яркость цветов без изменения исходной палитры.
        local luminance=299*color.red+587*color.green+114*color.blue
        if luminance<darkest then darkest,dark=luminance,index end
        if luminance>lightest then lightest,light=luminance,index end
      end
    end
    assert(dark~=nil,"В палитре нет непрозрачного цвета для сетки.")
  end
  local edge={}
  for y,row in ipairs(mask.rows) do
    for _,x in ipairs(row) do
      local sx,sy=mask.bounds.x+x,mask.bounds.y+y-1
      if not mask.selection:contains(sx-1,sy) or not mask.selection:contains(sx+1,sy)
        or not mask.selection:contains(sx,sy-1) or not mask.selection:contains(sx,sy+1) then
        edge[#edge+1]={x,y-1}
      end
    end
  end
  local cells=offsets(geometry)
  cells[#cells+1]={0,0}
  for _,p in ipairs(cells) do
    for _,point in ipairs(edge) do
      local x=mask.bounds.x+p[1]+point[1]-area.x
      local y=mask.bounds.y+p[2]+point[2]-area.y
      image:drawPixel(x,y,(not solid and (x+y)%2==0) and light or dark)
    end
  end
  return image
end

-- Независимые рисунки хранятся в документе, включая временно скрытые режимом REPEAT.
local function emptyNeighbors()
  return {modes={false,false,false,false,false,false},
    bases={"","","","","",""},drawings={"","","","","",""}}
end

local function readNeighbors(data, frame)
  local result, records=emptyNeighbors(),{}
  if data and data.neighbors then
    for i=1,#data.neighbors do
      local entry=data.neighbors[i]
      records[#records+1]={frame=entry.frame,payload=entry.payload}
      if entry.frame==frame then
        local state=json.decode(entry.payload)
        for n=1,6 do
          result.modes[n]=state.modes[n]==true
          result.bases[n]=state.bases[n]
          result.drawings[n]=state.drawings[n]
        end
      end
    end
  end
  return result,records
end

local function encodedImage(image)
  return (image.bytes:gsub(".",function(c)return string.format("%02x",c:byte())end))
end

local function decodedImage(sprite, mask, bytes)
  local image=transparentImage(sprite,mask.bounds.width,mask.bounds.height)
  local raw=bytes:gsub("..",function(pair)return string.char(tonumber(pair,16))end)
  assert(#raw==#image.bytes,"Размер сохранённой клетки отличается от маски.")
  image.bytes=raw
  return image
end

-- Заменяем только точные пиксели одной клетки, сохраняя всё остальное в исходном cel.
local function replaceRegion(sprite,layer,frame,mask,tile,protected)
  local cel=layer:cel(frame)
  local b=mask.bounds
  local left=cel and math.min(b.x,cel.position.x) or b.x
  local top=cel and math.min(b.y,cel.position.y) or b.y
  local right=cel and math.max(b.x+b.width,cel.position.x+cel.image.width) or b.x+b.width
  local bottom=cel and math.max(b.y+b.height,cel.position.y+cel.image.height) or b.y+b.height
  assert((right-left)*(bottom-top)<=16777216,"Исходный cel слишком велик для переключения клетки.")
  local image=transparentImage(sprite,right-left,bottom-top)
  if cel then image:drawImage(cel.image,Point(cel.position.x-left,cel.position.y-top)) end
  for y,row in ipairs(mask.rows) do
    for _,x in ipairs(row) do
      if not protected or not protected:contains(b.x+x,b.y+y-1) then
        image:drawPixel(b.x+x-left,b.y+y-1-top,tile:getPixel(x,y-1))
      end
    end
  end
  if cel then cel.image=image;cel.position=Point(left,top)
  else sprite:newCel(layer,frame,image,Point(left,top)) end
end

-- Производный слой обновляется без записи в Undo, исходный cel не затрагивается.
local function putDerived(cel, image)
  assert(cel.image.width==image.width and cel.image.height==image.height,
    "Размер служебного слоя изменился. Выключи и снова включи режим.")
  cel.image.bytes=image.bytes
  -- Уведомляем окна документа, включая Preview, не меняя видимость и историю Undo.
  local layer=cel.layer
  layer.isVisible=layer.isVisible
end

-- Не снимаем выделение, если пользователь уже заменил его собственным.
local function sameSelection(selection, mask)
  if selection.isEmpty then return false end
  local a, b = selection.bounds, mask.bounds
  if a.x ~= b.x or a.y ~= b.y or a.width ~= b.width or a.height ~= b.height then
    return false
  end
  for y = b.y, b.y + b.height - 1 do
    for x = b.x, b.x + b.width - 1 do
      if selection:contains(x, y) ~= mask.selection:contains(x, y) then return false end
    end
  end
  return true
end

-- Контроллер не зависит от окна и проверяется на нативных документах Aseprite.
function Hex.controller()
  local self = { enabled=false, closed=false, dirty=false, events=0,
    snapshots=0, tile=nil, error=nil, message="Выдели гекс и включи режим.", sessions={}, suspended={} }
  self.geometry, self.repeatOn = Hex.geometry(1,1,1), true
  self.overlap=0
  self.gridOn=true
  self.gridOpacity,self.gridSolid=50,false
  self.neighborModes=emptyNeighbors().modes
  local binding, changeListener, saveListener

  local function editingMask(state)
    local selection=Selection()
    selection:add(binding.mask.selection)
    for i,p in ipairs(offsets(self.geometry)) do
      if state.modes[i] then selection:add(neighborMask(binding.mask,p).selection) end
    end
    return {selection=selection,bounds=selection.bounds}
  end

  local function blankCopies()
    if not binding or not binding.copies or not alive(binding.sprite) then return end
    pcall(function()
      local cel=binding.copies:cel(binding.frame)
      if cel then putDerived(cel,transparentImage(binding.sprite,cel.image.width,cel.image.height)) end
    end)
    pcall(function()
      if binding.grid then binding.grid.isVisible=false end
    end)
    app.refresh()
  end

  local function renderGrid()
    local cel=binding.grid:cel(binding.frame)
    if self.renderedGrid==self.gridOn and self.renderedGridId==cel.image.id
      and binding.grid.isVisible==self.gridOn then return end
    -- Штатная видимость уведомляет редактор, запись bytes этого не делает.
    binding.grid.isVisible=self.gridOn
    self.renderedGrid,self.renderedGridId=self.gridOn,cel.image.id
    app.refresh()
  end

  local function saveMask(state)
    state=state or binding.neighbors
    local m=binding.mask
    local cel=binding.copies:cel(binding.frame)
    local records={}
    for _,entry in ipairs(binding.records) do
      if entry.frame~=binding.frame then records[#records+1]=entry end
    end
    records[#records+1]={frame=binding.frame,payload=json.encode(state)}
    binding.copies.data=marker..json.encode{source=tostring(binding.layer.uuid),
      frame=binding.frame, x=m.bounds.x-cel.position.x, y=m.bounds.y-cel.position.y,
      width=m.bounds.width,height=m.bounds.height,model="custom-mask",rows=m.rows,overlap=self.overlap,
      stepX=self.geometry.stepX,rowX=self.geometry.rowX,rowY=self.geometry.rowY,neighbors=records}
    binding.records=records
  end

  local function prepareCopies()
    local sprite,source,mask=binding.sprite,binding.layer,binding.mask
    local area=Hex.footprint(mask,self.geometry)
    assert(area.width*area.height<=16777216,
      "Область повторов слишком велика. Уменьши смещения сетки.")
    local left,top=math.min(0,area.x),math.min(0,area.y)
    local right=math.max(sprite.width,area.x+area.width)
    local bottom=math.max(sprite.height,area.y+area.height)
    app.transaction("Hex Repeat: подготовка холста",function()
      if left<0 or top<0 or right>sprite.width or bottom>sprite.height then
        sprite:crop(left,top,right-left,bottom-top)
      end
      if not binding.copies then
        local copies=sprite:newLayer()
        copies.name="Hex Repeat — копии"
        copies.isEditable=false
        binding.copies=copies
      end
      local copies=binding.copies
      if copies.parent~=source.parent then copies.parent=source.parent end
      local index=source.stackIndex
      if copies.stackIndex<index then index=index-1 end
      if copies.stackIndex~=index then copies.stackIndex=index end
      copies.opacity=source.opacity
      copies.blendMode=source.blendMode
      copies.isVisible=true
      local position=Point(area.x-left,area.y-top)
      local image=transparentImage(sprite,area.width,area.height)
      local cel=copies:cel(binding.frame)
      if cel then cel.image=image;cel.position=position
      else sprite:newCel(copies,binding.frame,image,position) end
      local sourceCel=source:cel(binding.frame)
      copies:cel(binding.frame).opacity=sourceCel and sourceCel.opacity or 255
      -- Переносим маски вместе с содержимым расширенного холста.
      if left~=0 or top~=0 then
        local seen={}
        for _,session in ipairs(self.sessions) do
          if session.sprite==sprite and not seen[session.mask] then
            seen[session.mask]=true
            movedMask(session.mask,-left,-top)
          end
        end
      end
      sprite.useLayerUuids=true
      saveMask()
      -- Reference-слой использует исходный цветовой режим и палитру документа.
      if not binding.grid then
        app.command.NewLayer{reference=true,name="Hex Repeat — сетка",ask=false}
        binding.grid=app.layer
        assert(binding.grid.isReference,"Не удалось создать Reference-слой сетки.")
        binding.grid.data=gridMarker..tostring(source.uuid)
      end
      local grid=binding.grid
      if grid.parent~=sprite then grid.parent=sprite end
      grid.stackIndex=#sprite.layers
      grid.isEditable=false
      grid.isVisible=self.gridOn
      grid.opacity=math.floor(255*self.gridOpacity/100+0.5)
      binding.gridImage=Hex.gridImage(mask,self.geometry,sprite,binding.frame,self.gridSolid)
      if grid:cel(binding.frame) then sprite:deleteCel(grid,binding.frame) end
      -- Передаём готовый контур сразу, чтобы экран не закешировал пустой Reference-cel.
      local gridCel=sprite:newCel(grid,binding.frame,binding.gridImage,position)
      gridCel.data=self.gridSolid and solidGridMarker or ""
      sprite.selection=editingMask(binding.neighbors).selection
    end)
    app.layer=source
    app.frame=binding.frame
    binding.width,binding.height=sprite.width,sprite.height
    binding.opacity,binding.blend,binding.parent=source.opacity,source.blendMode,source.parent
    local sourceCel=source:cel(binding.frame)
    binding.celOpacity=sourceCel and sourceCel.opacity or 255
    self.copies=binding.copies
    self.grid=binding.grid
    self.renderedGrid,self.renderedGridId=nil,nil
  end

  local function copiesImage(tile,output)
    local image=transparentImage(binding.sprite,output.image.width,output.image.height)
    if self.repeatOn then
      local g,m=self.geometry,binding.mask
      for i,p in ipairs(offsets(g)) do
        if not binding.neighbors.modes[i] then
          image:drawImage(tile,Point(m.bounds.x+p[1]-output.position.x,m.bounds.y+p[2]-output.position.y))
        end
      end
      -- Копии не заполняют прозрачность центра и самостоятельных клеток.
      local clear=binding.sprite.colorMode==ColorMode.INDEXED and binding.sprite.transparentColor or 0
      local function clearMask(mask)
        for y,row in ipairs(mask.rows) do
          for _,x in ipairs(row) do image:drawPixel(mask.bounds.x+x-output.position.x,
            mask.bounds.y+y-1-output.position.y,clear) end
        end
      end
      clearMask(m)
      for i,p in ipairs(offsets(g)) do
        if binding.neighbors.modes[i] then clearMask(neighborMask(m,p)) end
      end
    end
    return image
  end

  -- Меняем расстояния вместе с рисунками DRAW, сохраняя общий исходный фон ячеек.
  local function applyLayout(mask,geometry,overlap)
    local sprite,source,frame=binding.sprite,binding.layer,binding.frame
    local oldMask,oldGeometry=binding.mask,self.geometry
    local frames,seen={},{}
    local data=metadata(binding.copies)
    local function collect(number)
      if number<1 or number>#sprite.frames then return end
      if seen[number] then return end
      seen[number]=true
      local state=readNeighbors(data,number)
      local item={frame=number,state=state,modes={},tiles={}}
      for i,p in ipairs(offsets(oldGeometry)) do
        item.modes[i]=state.modes[i]
        if state.modes[i] then
          local region=neighborMask(oldMask,p)
          item.tiles[i]=Hex.captureNative(sprite,source,number,region)
          assert(state.bases[i]~="","Нет сохранённого исходного фона самостоятельной клетки.")
          decodedImage(sprite,region,state.bases[i])
        end
      end
      frames[#frames+1]=item
    end
    collect(frame)
    for _,record in ipairs(binding.records) do collect(record.frame) end
    local area=Hex.footprint(mask,geometry)
    assert(area.width*area.height<=16777216,"Область повторов слишком велика.")
    app.transaction("Hex Repeat: размер и наложение сетки",function()
      -- Снимаем все самостоятельные клетки со старых мест, не меняя центральный рисунок.
      for _,item in ipairs(frames) do
        for i,p in ipairs(offsets(oldGeometry)) do
          if item.modes[i] then
            local region=neighborMask(oldMask,p)
            item.state.drawings[i]=encodedImage(item.tiles[i])
            replaceRegion(sprite,source,item.frame,region,
              decodedImage(sprite,region,item.state.bases[i]),oldMask.selection)
          end
        end
      end
      self.geometry,self.overlap=geometry,overlap
      binding.mask=mask
      binding.maskRows=json.encode(mask.rows)
      for _,session in ipairs(self.sessions) do
        if session.sprite==sprite and session.layer==source then session.mask=mask end
      end
      -- Подготовка переносит все слои при необходимом расширении холста.
      binding.neighbors=frames[1].state
      prepareCopies()
      for _,item in ipairs(frames) do
        binding.frame,binding.neighbors=item.frame,item.state
        local state=item.state
        state.modes=emptyNeighbors().modes
        state.bases=emptyNeighbors().bases
        -- Сохраняем фон всех новых мест до размещения первого DRAW.
        for i,p in ipairs(offsets(geometry)) do
          state.bases[i]=encodedImage(Hex.captureNative(sprite,source,item.frame,neighborMask(mask,p)))
        end
        for i,p in ipairs(offsets(geometry)) do
          if item.modes[i] then
            replaceRegion(sprite,source,item.frame,neighborMask(mask,p),item.tiles[i],editingMask(state).selection)
            state.modes[i]=true
          end
        end
        self.neighborModes=state.modes
        prepareCopies()
        local output=binding.copies:cel(item.frame)
        output.image=copiesImage(Hex.captureNative(sprite,source,item.frame,mask),output)
      end
      binding.frame=frame
      for _,item in ipairs(frames) do if item.frame==frame then binding.neighbors=item.state end end
      self.neighborModes=binding.neighbors.modes
      local sourceCel=source:cel(frame)
      binding.celOpacity=sourceCel and sourceCel.opacity or 255
      app.layer=source;app.frame=frame
      saveMask()
      sprite.selection=editingMask(binding.neighbors).selection
    end)
    self.pendingTile=Hex.captureNative(sprite,source,frame,binding.mask)
    self.dirty=true
  end

  function self.setOverlap(value)
    if self.enabled then
      assert(app.sprite==binding.sprite and app.layer==binding.layer,"Выбери исходный слой.")
      local geometry=Hex.sizeGeometry(binding.mask.bounds,value)
      if value~=self.overlap then
        applyLayout(binding.mask,geometry,value)
      end
    else
      assert(type(value)=="number" and value==math.floor(value) and value>=0 and value<=7,
        "Наложение по вертикали должно быть от 0 до 7 пикселей.")
      self.overlap,self.overlapOverride=value,value
    end
  end

  function self.setRepeats(value)
    self.repeatOn=value==true
    self.dirty=true
  end

  function self.setGrid(value)
    self.gridOn=value==true
    if self.enabled and binding and alive(binding.sprite) then renderGrid() end
  end

  function self.getGridOpacity()
    if self.enabled and binding then
      self.gridOpacity=math.floor(binding.grid.opacity*100/255+0.5)
    end
    return self.gridOpacity
  end

  function self.setGridOpacity(value)
    assert(type(value)=="number" and value==math.floor(value) and value>=0 and value<=100,
      "Непрозрачность сетки должна быть от 0 до 100%.")
    self.gridOpacity=value
    if self.enabled and binding and alive(binding.sprite) then
      -- Непрозрачность меняет только служебный слой, индексы и палитра сохраняются.
      local opacity=math.floor(255*value/100+0.5)
      if binding.grid.opacity~=opacity then
        app.transaction("Hex Repeat: непрозрачность сетки",function()binding.grid.opacity=opacity end)
        app.refresh()
      end
    end
  end

  function self.getGridSolid()
    if self.enabled and binding then
      self.gridSolid=binding.grid:cel(binding.frame).data==solidGridMarker
    end
    return self.gridSolid
  end

  function self.setGridSolid(value)
    self.gridSolid=value==true
    if self.enabled and binding and alive(binding.sprite) then
      local cel=binding.grid:cel(binding.frame)
      local data=self.gridSolid and solidGridMarker or ""
      if cel.data~=data then
        -- Создаём готовую обводку в исходном формате, не затрагивая рисунок.
        local image=Hex.gridImage(binding.mask,self.geometry,binding.sprite,binding.frame,self.gridSolid)
        app.transaction("Hex Repeat: сплошной контур",function()cel.image=image;cel.data=data end)
        binding.gridImage=image
        app.refresh()
      end
    end
  end

  local function detach()
    if binding and changeListener and alive(binding.sprite) then
      pcall(function() binding.sprite.events:off(changeListener) end)
    end
    binding, changeListener = nil, nil
    if saveListener then app.events:off(saveListener);saveListener=nil end
  end

  function self.disable(keepMask)
    blankCopies()
    self.enabled = false
    if not keepMask and binding and alive(binding.sprite) then
      pcall(function()
        if binding.sprite.undoHistory.redoSteps==0
          and sameSelection(binding.sprite.selection, editingMask(binding.neighbors)) then
          binding.sprite.selection:deselect()
        end
      end)
    end
    detach()
    self.tile, self.pendingTile, self.lastBytes, self.dirty, self.copies = nil, nil, nil, false, nil
    self.sourceName = nil
    self.grid=nil
    self.message = "Режим выключен. Выбери слой."
  end

  -- Повторно используем подписки после возврата, не создавая слои и шаги Undo.
  local function attachBindingEvents()
    local sprite,layer=binding.sprite,binding.layer
    changeListener = sprite.events:on("change", function()
      if not self.closed then
        self.events = self.events + 1
        local data=metadata(binding.copies)
        local maskRows=data and data.rows and json.encode(data.rows)
        -- Undo/Redo наложения возвращает параметры маски вместе с документом.
        if data and data.overlap~=nil and (data.overlap~=self.overlap
          or maskRows~=binding.maskRows
          or data.width~=binding.mask.bounds.width or data.height~=binding.mask.bounds.height) then
          local cel=binding.copies:cel(binding.frame)
          if cel then
            binding.mask=storedMask(data,Rectangle(cel.position.x+data.x,cel.position.y+data.y,
              data.width,data.height),sprite)
            self.overlap=data.overlap
            binding.maskRows=maskRows
            self.geometry=Hex.sizeGeometry(binding.mask.bounds,self.overlap)
            self.cellWidth,self.cellHeight=data.width,data.height
            binding.width,binding.height=sprite.width,sprite.height
            for _,session in ipairs(self.sessions) do
              if session.sprite==sprite and session.layer==layer then session.mask=binding.mask end
            end
          end
        end
        -- Undo/Redo возвращает режимы и сохранённые рисунки вместе с исходным cel.
        binding.neighbors,binding.records=readNeighbors(data,binding.frame)
        self.neighborModes=binding.neighbors.modes
        local ok,tile=pcall(Hex.captureNative,sprite,layer,binding.frame,binding.mask)
        if ok then self.pendingTile=tile;self.dirty=true
        else self.error="Не удалось прочитать рисунок. Нажми «Обновить»." end
      end
    end)
    saveListener=app.events:on("beforecommand",function(ev)
      if self.enabled and ev and (ev.name=="SaveFile" or ev.name=="SaveFileAs"
        or ev.name=="SaveFileCopyAs" or ev.name=="ExportSpriteSheet") then
        local ok,problem=pcall(function()self.flush(true)end)
        if not ok then self.disable();self.error=tostring(problem) end
      end
    end)
  end

  local function currentBinding(candidate)
    local ok,active=pcall(function()
      return app.sprite==candidate.sprite and app.layer==candidate.layer
        and app.frame and app.frame.frameNumber==candidate.frame
        and candidate.layer.isEditable and candidate.layer.isVisible
        and candidate.sprite.width==candidate.width and candidate.sprite.height==candidate.height
        and candidate.copies:cel(candidate.frame)~=nil and candidate.grid:cel(candidate.frame)~=nil
        and candidate.layer.opacity==candidate.opacity and candidate.layer.blendMode==candidate.blend
        and candidate.layer.parent==candidate.parent
        and (candidate.layer:cel(candidate.frame) and candidate.layer:cel(candidate.frame).opacity or 255)==candidate.celOpacity
    end)
    return ok and active
  end

  function self.suspend()
    if not self.enabled or not binding then return end
    local saved={binding=binding,geometry=self.geometry,overlap=self.overlap,repeatOn=self.repeatOn,
      gridOn=self.gridOn,gridOpacity=self.getGridOpacity(),gridSolid=self.getGridSolid()}
    self.disable(true)
    self.suspended[#self.suspended+1]=saved
    self.message="Режим приостановлен на другом холсте."
  end

  function self.enable()
    assert(not self.closed, "Панель уже закрыта.")
    local sprite, layer, frame = app.sprite, app.layer, app.frame
    assert(alive(sprite), "Открой холст и выбери слой.")
    local requestedMask
    if not sprite.selection.isEmpty then requestedMask=Selection();requestedMask:add(sprite.selection) end
    self.disable()
    -- Явное включение заменяет прежнюю приостановленную работу на этом документе.
    for i=#self.suspended,1,-1 do
      if self.suspended[i].binding.sprite==sprite then table.remove(self.suspended,i) end
    end
    assert(layer and not layer.isGroup and not layer.isTilemap and not layer.isReference,
      "Выбери обычный растровый слой.")
    assert(not metadata(layer),"Выбери исходный слой, а не служебные копии.")
    assert(not layer.isBackground,"Преобразуй Background в обычный слой с прозрачностью.")
    assert(sprite.colorMode == ColorMode.RGB or sprite.colorMode == ColorMode.INDEXED,
      "Поддерживаются RGB и Indexed.")
    assert(layer.isEditable and layer.isVisible, "Разблокируй и покажи выбранный слой.")
    local saved
    for _, item in ipairs(self.sessions) do
      if item.sprite == sprite and item.layer == layer then saved = item end
    end
    local copies,data=findCopies(sprite,layer)
    local neighbors,records=readNeighbors(data,frame.frameNumber)
    local persistedMask
    if copies and data and (copies:cel(frame) or copies:cel(data.frame)) then
      local cel=copies:cel(frame) or copies:cel(data.frame)
      local cell=Rectangle(cel.position.x+data.x,cel.position.y+data.y,data.width,data.height)
      persistedMask=storedMask(data,cell,sprite)
    end
    -- Не принимаем собственное объединённое выделение за новую центральную клетку.
    if requestedMask and saved then
      local union=Selection()
      union:add(saved.mask.selection)
      for i,p in ipairs(offsets(data and Hex.geometry(data.stepX,data.rowX,data.rowY) or self.geometry)) do
        if neighbors.modes[i] then union:add(neighborMask(saved.mask,p).selection) end
      end
      if sameSelection(requestedMask,{selection=union,bounds=union.bounds}) then requestedMask=nil end
    elseif requestedMask and persistedMask then
      local union=Selection()
      union:add(persistedMask.selection)
      for i,p in ipairs(offsets(Hex.geometry(data.stepX,data.rowX,data.rowY))) do
        if neighbors.modes[i] then union:add(neighborMask(persistedMask,p).selection) end
      end
      if sameSelection(requestedMask,{selection=union,bounds=union.bounds}) then requestedMask=nil end
    end
    local cell=requestedMask and Rectangle(requestedMask.bounds)
      or (persistedMask and Rectangle(persistedMask.bounds))
      or (saved and Rectangle(saved.mask.bounds))
    if persistedMask and (cell.x~=persistedMask.bounds.x or cell.y~=persistedMask.bounds.y
      or cell.width~=persistedMask.bounds.width or cell.height~=persistedMask.bounds.height) then
      for _,entry in ipairs(records) do
        local state=json.decode(entry.payload)
        for i=1,6 do
          assert(not state.modes[i] and state.drawings[i]=="",
            "У слоя есть самостоятельные клетки. Для другого размера или положения ячейки используй новый исходный слой.")
        end
      end
    end
    -- Новую форму берём только из выделения, сохранённую восстанавливаем без изменений.
    local mask=requestedMask and Hex.mask(requestedMask,sprite) or persistedMask or (saved and saved.mask)
    assert(mask,"Выдели точную форму одного гекса. Без выделения можно восстановить только сохранённую маску.")
    cell=mask.bounds
    local overlap=self.overlapOverride
    if overlap==nil then
      if data and data.overlap~=nil then overlap=data.overlap
      elseif data then overlap=math.max(0,math.min(7,cell.height-data.rowY,cell.height-1))
      else overlap=Hex.defaultOverlap(mask) end
    end
    local geometry=Hex.sizeGeometry(cell,overlap)
    local previousGeometry=data and Hex.geometry(data.stepX,data.rowX,data.rowY)
    local migrate=persistedMask and (not sameSelection(mask.selection,persistedMask)
      or previousGeometry.stepX~=geometry.stepX or previousGeometry.rowX~=geometry.rowX
      or previousGeometry.rowY~=geometry.rowY)
    local initialMask=migrate and persistedMask or mask
    if saved then saved.mask=initialMask
    else self.sessions[#self.sessions+1]={sprite=sprite,layer=layer,mask=initialMask} end
    self.geometry=migrate and previousGeometry or geometry
    self.overlap=overlap
    self.cellWidth,self.cellHeight=cell.width,cell.height
    binding = { sprite=sprite, layer=layer, frame=frame.frameNumber, mask=initialMask,copies=copies,
      maskRows=json.encode(initialMask.rows),
      neighbors=neighbors,records=records,grid=findGrid(sprite,layer) }
    self.neighborModes=neighbors.modes
    local prepared,problem=pcall(function()
      if migrate then applyLayout(mask,geometry,overlap) else prepareCopies() end
    end)
    if not prepared then detach();error(problem,0) end
    self.overlapOverride=nil
    -- Снимаем готовый рисунок после изменения, обработчик только читает документ.
    attachBindingEvents()
    self.pendingTile=Hex.captureNative(sprite,layer,binding.frame,binding.mask)
    self.enabled, self.dirty, self.error = true, true, nil
    self.sourceName = layer.name
    self.message = "Рисуй на основном холсте."
  end

  function self.resume()
    if self.enabled or self.closed then return false end
    for i=#self.suspended,1,-1 do
      local saved=self.suspended[i]
      local candidate=saved.binding
      if not alive(candidate.sprite) then table.remove(self.suspended,i)
      elseif app.sprite==candidate.sprite and app.layer==candidate.layer
        and app.frame and app.frame.frameNumber==candidate.frame then
        table.remove(self.suspended,i)
        -- Изменённый холст, удалённые слои и отменённую подготовку не восстанавливаем.
        if not currentBinding(candidate) then return false end
        local ok,tile,neighbors,records=pcall(function()
          local n,r=readNeighbors(metadata(candidate.copies),candidate.frame)
          return Hex.captureNative(candidate.sprite,candidate.layer,candidate.frame,candidate.mask),n,r
        end)
        if not ok then self.error="Не удалось восстановить Hex Repeat. Включи режим вручную.";return false end
        binding=candidate
        self.geometry,self.repeatOn,self.overlap=saved.geometry,saved.repeatOn,saved.overlap
        self.cellWidth,self.cellHeight=binding.mask.bounds.width,binding.mask.bounds.height
        self.gridOn,self.gridOpacity,self.gridSolid=saved.gridOn,saved.gridOpacity,saved.gridSolid
        binding.neighbors,binding.records=neighbors,records
        self.neighborModes=neighbors.modes
        self.pendingTile,self.tile,self.lastBytes=tile,nil,nil
        self.copies,self.grid,self.sourceName=binding.copies,binding.grid,binding.layer.name
        self.renderedGrid,self.renderedGridId=nil,nil
        attachBindingEvents()
        self.enabled,self.dirty,self.error=true,true,nil
        self.message="Режим восстановлен. Рисуй на холсте."
        return true
      end
    end
    return false
  end

  function self.flush(poll)
    if self.closed or not self.enabled then return false end
    -- Сначала исключаем удалённый документ, затем обращаемся к его объектам.
    if not alive(binding.sprite) then
      self.disable()
      self.message = "Открой холст и включи режим."
      return false
    end
    if app.sprite~=binding.sprite then self.suspend();return false end
    if not currentBinding(binding) then
      self.disable()
      self.message = "Холст или слой сменился. Включи режим."
      return false
    end
    renderGrid()
    if not self.dirty and not poll then return false end
    -- При удержании кисти cel может быть промежуточным. Таймер его не перечитывает.
    -- Пустой снимок от завершённого изменения при этом остаётся настоящим удалением.
    local tile = self.pendingTile or self.tile
    if not tile then return false end
    local bytes = tile.bytes
    local dirty=self.dirty
    self.dirty = false
    local output=binding.copies:cel(binding.frame)
    -- Сверяем также производный cel после Undo/Redo и ручных команд пользователя.
    if bytes == self.lastBytes and not dirty and self.renderedRepeat==self.repeatOn
      and self.renderedId==output.image.id then return false end
    local image=copiesImage(tile,output)
    putDerived(output,image)
    self.renderedRepeat,self.renderedId=self.repeatOn,output.image.id
    self.tile, self.lastBytes = tile, bytes
    self.snapshots = self.snapshots + 1
    app.refresh()
    return true
  end

  function self.toggleNeighbor(index)
    assert(self.enabled and binding,"Сначала включи режим Hex Repeat.")
    assert(index>=1 and index<=6,"Неизвестная соседняя клетка.")
    assert(app.sprite==binding.sprite and app.layer==binding.layer,
      "Выбери исходный слой.")
    local positions=offsets(self.geometry)
    local state=emptyNeighbors()
    for i=1,6 do
      state.modes[i]=binding.neighbors.modes[i]
      state.bases[i]=binding.neighbors.bases[i]
      state.drawings[i]=binding.neighbors.drawings[i]
    end
    local sprite,source,frame=binding.sprite,binding.layer,binding.frame
    local hasDraw=false
    for _,draw in ipairs(state.modes) do if draw then hasDraw=true;break end end
    -- До первого DRAW запоминаем общий исходный фон всех соседей.
    -- Так пересечение не сохраняет чужой временный рисунок как исходный фон.
    if not hasDraw then
      for i,p in ipairs(positions) do
        state.bases[i]=encodedImage(Hex.captureNative(sprite,source,frame,neighborMask(binding.mask,p)))
      end
    else
      -- В старых документах фон запоминался отдельно при включении каждого соседа.
      -- Недостающие снимки восстанавливаем из исходного cel и фонов активных клеток.
      for i,p in ipairs(positions) do
        if state.bases[i]=="" then
          local target=neighborMask(binding.mask,p)
          local base=Hex.captureNative(sprite,source,frame,target)
          for j,q in ipairs(positions) do
            if state.modes[j] then
              local active=neighborMask(binding.mask,q)
              local original=decodedImage(sprite,active,state.bases[j])
              for y,row in ipairs(active.rows) do
                for _,x in ipairs(row) do
                  local sx,sy=active.bounds.x+x,active.bounds.y+y-1
                  if target.selection:contains(sx,sy) then
                    base:drawPixel(sx-target.bounds.x,sy-target.bounds.y,original:getPixel(x,y-1))
                  end
                end
              end
            end
          end
          state.bases[i]=encodedImage(base)
        end
      end
    end
    local mask=neighborMask(binding.mask,positions[index])
    local current=Hex.captureNative(sprite,source,frame,mask)
    local protected=editingMask(state).selection
    local replacement
    if state.modes[index] then
      state.drawings[index]=encodedImage(current)
      replacement=decodedImage(sprite,mask,state.bases[index])
    else
      if state.drawings[index]~="" then
        replacement=decodedImage(sprite,mask,state.drawings[index])
      else
        replacement=Hex.captureNative(sprite,source,frame,binding.mask)
        replacement:drawImage(current)
      end
    end
    state.modes[index]=not state.modes[index]
    -- При выключении сохраняем всё, что по-прежнему принадлежит центру или DRAW.
    if not state.modes[index] then protected=editingMask(state).selection end
    app.transaction("Hex Repeat: REPEAT / DRAW",function()
      replaceRegion(sprite,source,frame,mask,replacement,protected)
      saveMask(state)
      sprite.selection=editingMask(state).selection
    end)
    binding.neighbors=state
    self.neighborModes=state.modes
    self.pendingTile=Hex.captureNative(sprite,source,frame,binding.mask)
    self.dirty=true
  end

  -- Явное обновление выполняется по кнопке панели, вне рисования на холсте.
  function self.refreshSource()
    assert(self.enabled and binding and alive(binding.sprite),"Сначала включи режим.")
    self.pendingTile=Hex.captureNative(binding.sprite,binding.layer,binding.frame,binding.mask)
    self.dirty=true
  end

  function self.restoreMask()
    assert(self.enabled and binding and alive(binding.sprite), "Сначала включи режим.")
    assert(app.sprite == binding.sprite and app.layer == binding.layer,
      "Выбери исходный слой.")
    binding.sprite.selection = editingMask(binding.neighbors).selection
  end

  function self.close()
    if self.closed then return end
    self.disable()
    self.closed = true
    self.sessions = {}
    self.suspended = {}
  end
  return self
end

-- В пакетной проверке возвращаем тот же контроллер без имитации модели изображения.
if app.params.module == "1" then return Hex end

if app.params.selftest == "1" then
  local sprite = Sprite(8, 8, ColorMode.RGB)
  local shape = Selection(Rectangle(2, 3, 2, 1))
  shape:add(Rectangle(2, 4, 1, 1))
  local image = Image(2, 2, ColorMode.RGB)
  local color = app.pixelColor.rgba(120, 200, 40, 255)
  image:clear(color)
  sprite:newCel(sprite.layers[1], 1, image, Point(2, 3))
  local result = Hex.capture(sprite, sprite.layers[1], 1, Hex.mask(shape, sprite))
  assert(result:getPixel(0, 0) == color and result:getPixel(1, 1) == 0)
  if app.params.report then
    local report = assert(io.open(app.params.report, "w"))
    report:write("PASS: exact mask, cel offset, RGBA capture\n")
    report:close()
  end
  sprite:close()
  return
end

-- Повторный запуск не создаёт второй таймер и конкурирующую панель.
if _G.hexRepeatPanel then
  _G.hexRepeatPanel:close()
end
if not app.isUIAvailable then return Hex end

local controller = Hex.controller()
local dialog, timer, fogDialog
local closing, busy = false, false
local requested, restoreRequested, refreshRequested = nil, false, false
local displayedMode, modeNeedsSync = false, false
local pendingRepeat, pendingNeighbor, pendingGrid, pendingGridOpacity, pendingGridSolid, pendingOverlap
local displayedOpacity, displayedSolid, gridControlsVisible=50,false,true
local displayedGeometry,displayedOverlap="unbound",0
local errorText = nil
local displayedError, copyNote = nil, nil
local errorScroll = 0
local errorCopyX = 218
local ticks = 0

local function cleanup()
  if fogDialog then fogDialog:close() end
  if closing then return end
  closing = true
  if timer then timer:stop() end
  controller.close()
  if _G.hexRepeatPanel == dialog then _G.hexRepeatPanel = nil end
end

-- Ошибки остаются в панели. Автоматических модальных окон при рисовании нет.
local function run(action, clearError)
  local ok, problem = pcall(action)
  if not ok then
    errorText = tostring(problem):gsub("^.-:%d+: ", "")
    return false
  end
  if clearError~=false then errorText = nil end
  return true
end

-- Считаем размер потока столбца с командами пропуска, вывода и конца.
local function fogColumnSize(column)
  local size,i=1,1
  while i<=42 do
    -- Пропуск нулей перед серией нужен только при наличии следующих данных.
    local first=i
    while i<=42 and column:byte(i)==0 do i=i+1 end
    if i>42 then break end
    if i>first then size=size+1 end
    -- Включаем команду вывода и все ненулевые байты серии.
    first=i
    while i<=42 and column:byte(i)~=0 do i=i+1 end
    size=size+1+i-first
  end
  return size
end

-- Оцениваем общую страницу по текущим пикселям слоя без записи файлов.
local function fogInfo(sprite,layer,source)
  assert(app.sprite==sprite and app.layer==layer,"Вернись на исходный слой FOG.")
  assert(sprite.width>=624 and #sprite.frames>=8,"Для расчёта нужны 13 ячеек и 8 кадров.")
  -- Расширяем контур шести сторон на все тринадцать ячеек первой строки.
  local rows={}
  for y,row in ipairs(source.rows) do
    local line={}
    for side=0,12 do
      for x=row[1],47-row[1] do line[#line+1]=side*48+x end
    end
    rows[y]=line
  end
  local area={bounds=Rectangle(0,source.bounds.y,624,42),rows=rows}
  local zero=string.rep("\0",42)
  local seen,unique,repeatCount,empty,size={},0,0,0,0
  -- Пустой столбец обозначается нулевым смещением без потока данных.
  local function account(column)
    if column==zero then empty=empty+1;return end
    if seen[column] then repeatCount=repeatCount+1;return end
    seen[column]=true
    unique=unique+1
    size=size+fogColumnSize(column)
  end
  -- Собираем столбцы снизу вверх, учитывая смещения изображений в кадрах.
  local idle,used={},{}
  for x=1,6 do used[x]={} end
  for frame=1,8 do
    local image=Hex.capture(sprite,layer,frame,area)
    idle[frame]={}
    for x=1,6 do
      local sides={}
      idle[frame][x]=sides
      for side=1,13 do
        local bytes={}
        local left=(side-1)*48+(x-1)*8
        for y=41,0,-1 do
          local byte=0
          for dx=0,7 do
            -- Учитываем непрозрачные пиксели так же, как в окне FOG.
            local opaque=app.pixelColor.rgbaA(image:getPixel(left+dx,y))>0
            byte=byte*2+(opaque and 1 or 0)
          end
          bytes[#bytes+1]=byte
        end
        local column=string.char(table.unpack(bytes))
        if side<=6 then
          sides[side]=column
          if column~=zero then used[x][side]=true end
        else
          account(column)
        end
      end
    end
  end
  -- Для каждого столбца оставляем только стороны, влияющие хотя бы на одну фазу.
  local idleTable,reconTable=0,7*8*6*2
  for x=1,6 do
    for frame=1,8 do
      local variants={zero}
      for side=1,6 do
        if used[x][side] then
          local part=idle[frame][x][side]
          -- Добавляем комбинации с очередной стороной через побитовое ИЛИ.
          for i=1,#variants do
            local bytes={}
            for y=1,42 do bytes[y]=variants[i]:byte(y) | part:byte(y) end
            variants[#variants+1]=string.char(table.unpack(bytes))
          end
        end
      end
      idleTable=idleTable+2*#variants
      for _,column in ipairs(variants) do account(column) end
    end
  end
  -- Сравниваем размер графики и двухбайтовых смещений с размером страницы.
  local total=size+idleTable+reconTable
  local count=unique+repeatCount+empty
  -- Проверяем число двухбайтовых ссылок и размещение в одной странице.
  local valid=count*2==idleTable+reconTable and total<=16384
  local name=app.fs.fileName(sprite.filename)
  local function bytes(n) return ("%d B"):format(n) end
  return {
    {name~="" and name or "Untitled"},false,
    {"Canvas",("%d x %d"):format(sprite.width,sprite.height)},
    {"Cell","48 x "..(source.bounds.y+42)},
    {"Hex","48 x 42"},{"Frames","8"},{"Idle","6"},{"Recon","7"},false,
    {"Idle combinations","64"},{"Unique columns",tostring(unique)},
    {"Duplicate columns",tostring(repeatCount)},{"Empty columns",tostring(empty)},
    {"Compression",("%.1f %%"):format(100*(1-size/(count*42)))},false,
    {"Idle table",bytes(idleTable)},{"Recon table",bytes(reconTable)},
    {"Graphics",bytes(size)},false,
    {"Total",bytes(total)},{"Available",bytes(16384)},
    {total<=16384 and "Free" or "Overflow",bytes(math.abs(16384-total)),total<=16384},
    false,{"Verification (size)",valid and "OK" or "ERROR",valid}
  }
end

-- Выводим расчёт в двух колонках с общей правой границей значений.
local function showFogInfo(report)
  local info=Dialog{title="FOG · Информация"}
  local height=12
  for _,row in ipairs(report) do height=height+(row and 17 or 10) end
  info:canvas{width=288,height=height,hexpand=false,vexpand=false,
    onpaint=function(ev)
      local gc=ev.context
      local right,y=gc.width-10,6
      gc.color=Color{r=35,g=35,b=35}
      gc:fillRect(Rectangle(0,0,gc.width,gc.height))
      for index,row in ipairs(report) do
        if row then
          -- Оставляем место для значения и сокращаем длинное имя файла.
          local value=row[2] or ""
          local x=right-gc:measureText(value).width
          local label=row[1]
          if index==1 and gc:measureText(label).width>right-10 then
            local chars={}
            for _,code in utf8.codes(label) do
              local char=utf8.char(code)
              if gc:measureText(table.concat(chars)..char.."...").width>right-10 then break end
              chars[#chars+1]=char
            end
            label=table.concat(chars).."..."
          end
          gc.color=index==1 and Color{r=255,g=219,b=122} or Color{r=212,g=216,b=221}
          gc:fillText(label,10,y)
          -- Выделяем остаток и результат проверки размера страницы.
          if row[3]~=nil then
            gc.color=row[3] and Color{r=126,g=222,b=143} or Color{r=255,g=121,b=108}
          end
          if row[2] then gc:fillText(value,x,y) end
          y=y+17
        else
          gc.color=Color{r=86,g=91,b=99}
          gc:fillRect(Rectangle(10,y+4,right-10,1))
          y=y+10
        end
      end
    end}
  info:newrow()
  info:button{text="OK",focus=true,onclick=function() info:close() end}
  info:show{wait=true}
end


-- Просмотр Idle, раскрытия центра и движения по шести направлениям.
-- Карта и результат объединения живут только в окне просмотра.
local function openFog()
  if fogDialog then fogDialog:close();return end
  local sprite,layer=app.sprite,app.layer
  assert(sprite and layer and layer.isImage,"Выбери слой с шестью гексами Idle.")
  -- Проверяем размер первой строки из шести ячеек Idle и наличие восьми фаз.
  assert(sprite.width>=288 and (sprite.height==48 or sprite.height>=64) and #sprite.frames>=8,
    "Нужны шесть ячеек 48×48 или 48×64 в первом ряду и минимум восемь кадров.")
  assert(sprite.colorMode==ColorMode.RGB or sprite.colorMode==ColorMode.INDEXED,
    "Для FOG нужен лист RGB или Indexed.")
  local directions={{1,0},{0,1},{-1,1},{-1,0},{0,-1},{1,-1}}
  -- Отступы контура взяты из нижних 42 строк разметки гекса.
  local inset={22,20,18,15,13,11,9,6,4,2}
  local rows,cells,lookup={},{},{}
  local function key(q,r) return q..","..r end
  -- Готовим точные координаты всех шести масок для чтения исходного слоя.
  for y=0,41 do
    local margin=inset[y+1] or inset[43-y] or 0
    local row={}
    for side=0,5 do
      for x=margin,47-margin do row[#row+1]=side*48+x end
    end
    rows[y+1]=row
  end
  -- Отсчитываем 42 строки гекса от нижнего края первой ячейки.
  local cellHeight=sprite.height==48 and 48 or 64
  local source={bounds=Rectangle(0,cellHeight-42,288,42),rows=rows}
  -- На полном листе после Idle расположены центр и шесть направлений движения.
  local modes={"Idle"}
  local mode,step=1,0
  local revealRows={}
  if sprite.width>=624 then
    modes={"Idle","Из центра","Вправо","Вниз вправо","Вниз влево","Влево","Вверх влево","Вверх вправо"}
    -- Читаем только один контур для каждой маски рассеивания.
    for y,row in ipairs(rows) do
      local line={}
      for x=row[1],47-row[1] do line[#line+1]=x end
      revealRows[y]=line
    end
  end
  -- Открываем центр и первое кольцо, второе кольцо оставляем закрытым.
  for r=-2,2 do
    for q=-2,2 do
      local radius=math.max(math.abs(q),math.abs(r),math.abs(q+r))
      if radius<=2 then
        local cell={x=96+48*q+24*r,y=64+32*r,q=q,r=r,visible=radius<2}
        cells[#cells+1]=cell
        lookup[key(q,r)]=cell
      end
    end
  end
  local dlg,clock,preview
  local grid,gridOpacity,gridSolid
  -- Строим прозрачный контур только для окна FOG, без слоёв в документе.
  local function fogGrid()
    local settings=dialog.data
    local opacity,solid=settings.gridOpacity,settings.gridSolid
    -- Повторно используем сетку, пока настройки основной панели не изменились.
    if grid and gridOpacity==opacity and gridSolid==solid then return grid end
    local overlay=Image(240,170,ColorMode.RGB)
    overlay:clear(0)
    local alpha=math.floor(255*opacity/100+0.5)
    local dark=app.pixelColor.rgba(0,0,0,alpha)
    local light=app.pixelColor.rgba(255,255,255,alpha)
    -- Находим край по четырём соседям, как в сетке основного просмотра.
    for y=0,41 do
      local margin=rows[y+1][1]
      local above=rows[y] and rows[y][1] or 48
      local below=rows[y+2] and rows[y+2][1] or 48
      local edge=math.max(margin+1,above,below)
      for x=margin,47-margin do
        if x<edge or x>=48-edge then
          for _,cell in ipairs(cells) do
            local px,py=cell.x+x,cell.y+y
            overlay:drawPixel(px,py,(not solid and (px+py)%2==0) and light or dark)
          end
        end
      end
    end
    grid,gridOpacity,gridSolid=overlay,opacity,solid
    return grid
  end
  local shifts={"Без сдвига","Алгоритм 04","Случайный старт"}
  -- Запоминаем фазу каждой ячейки, включая пока закрытые гексы.
  local function shuffleIdle()
    for _,cell in ipairs(cells) do cell.startPhase=math.random(0,7) end
  end
  -- Окно FOG ведёт собственный отсчёт кадров независимо от холста.
  local tick=0
  local land=app.pixelColor.rgba(0,192,0,255)
  local dark=app.pixelColor.rgba(0,0,0,255)
  local function redraw()
    local images,blocked={},{}
    local output=Image(240,170,ColorMode.RGB)
    output:clear(dark)
    -- Отдельная карта движения сохраняет ручную раскладку Idle.
    local visible,reveal={},{}
    local idleTick=mode==1 and tick or step%8
    local shift=dlg.data.fogIdle
    for _,cell in ipairs(cells) do
      visible[cell]=cell.visible
      if mode~=1 then
        -- При движении открываются три гекса за границей первого кольца.
        local q,r=cell.q,cell.r
        local radius=math.max(math.abs(q),math.abs(r),math.abs(q+r))
        if mode==2 then
          -- Первая волна открывает центр, вторая одновременно открывает шесть соседей.
          visible[cell]=step<48 and (radius==0 or (radius==1 and tick>=8))
          if visible[cell] then
            if radius==0 and tick<8 then
              reveal[cell]=6
            elseif radius==1 then
              -- Для каждого соседа читаем маску движения от центра к нему.
              for index,side in ipairs(directions) do
                if q==side[1] and r==side[2] then reveal[cell]=6+index;break end
              end
            end
          end
        else
          local d=directions[mode-2]
          local x,y=q-d[1],r-d[2]
          visible[cell]=radius<=1
          if radius==2 and step<32 and math.max(math.abs(x),math.abs(y),math.abs(x+y))<=1 then
            -- Выбираем направление от переднего гекса к каждому новому соседу.
            visible[cell]=true
            for index,side in ipairs(directions) do
              if x==side[1] and y==side[2] then reveal[cell]=6+index;break end
            end
          end
        end
      end
    end
    -- Для каждой клетки находим закрытые стороны в порядке E, SE, SW, W, NW, NE.
    for _,cell in ipairs(cells) do
      if visible[cell] then
        local sides={}
        for index,d in ipairs(directions) do
          local other=lookup[key(cell.q+d[1],cell.r+d[2])]
          if not other or not visible[other] then sides[#sides+1]=(index-1)*48 end
        end
        -- Смещаем только Idle, сохраняя общий кадр рассеивания.
        local offset=0
        if shift==shifts[2] then offset=cell.q+3*cell.r
        elseif shift==shifts[3] then offset=cell.startPhase end
        local phase=(idleTick+offset)%8+1
        if not images[phase] then images[phase]=Hex.capture(sprite,layer,phase,source) end
        local image=images[phase]
        -- Сдвиг Idle не меняет выбранную фазу раскрытия.
        local curtain
        if reveal[cell] then
          local bounds=Rectangle(reveal[cell]*48,source.bounds.y,48,42)
          curtain=Hex.capture(sprite,layer,tick%8+1,{bounds=bounds,rows=revealRows})
        end
        -- В общей части двух гексов чёрный пиксель любой маски имеет приоритет.
        for y=0,41 do
          local margin=inset[y+1] or inset[43-y] or 0
          for x=margin,47-margin do
            local covered=curtain and app.pixelColor.rgbaA(curtain:getPixel(x,y))>0
            for _,offset in ipairs(sides) do
              if app.pixelColor.rgbaA(image:getPixel(offset+x,y))>0 then covered=true;break end
            end
            local px,py=cell.x+x,cell.y+y
            local index=py*240+px
            if covered then blocked[index]=true end
            output:drawPixel(px,py,blocked[index] and dark or land)
          end
        end
      end
    end
    preview=output
    dlg:repaint()
  end
  local syncingFrame=false
  local lastTime=""
  -- Считаем оставшееся время по длительностям кадров документа в порядке показа.
  local function transitionTime(span)
    local count,position,reverse,title=span,step,false,"Раскрытие"
    if step>=2*span+16 then
      count,position,title=8,step-2*span-16,"Пауза"
    elseif step>=span+16 then
      position,reverse,title=step-span-16,true,"Закрытие"
    elseif step>=span then
      count,position,title=16,step-span,"Idle"
    end
    -- Уточняем текущую волну для двухэтапного перехода.
    if mode==2 and (step<span or reverse) then
      title=title..(tick<8 and " центра" or " кольца")
    end
    local frames=sprite.frames
    local remaining,total,interval=0,0,0
    for i=0,count-1 do
      local index=reverse and count-1-i or i
      local duration=frames[index%8+1].duration
      total=total+duration
      if i>=position then remaining=remaining+duration end
      if i==position then interval=duration end
    end
    return ("%s · осталось %.0f / %.0f мс"):format(title,remaining*1000,total*1000),interval
  end
  local function refreshFog(advance)
    if app.sprite~=sprite or app.layer~=layer then
      if preview then preview=nil;dlg:repaint() end
      return
    end
    -- После раскрытия проигрываем два цикла Idle, закрываем поле и выдерживаем паузу.
    local span=mode==2 and 16 or 8
    if advance and dlg.data.fogPlay then
      step=(step+1)%(mode==1 and 8 or 2*span+24)
      if step<span then tick=step
      elseif step<span+16 then tick=span-1
      elseif step<2*span+16 then tick=2*span+15-step
      else tick=0 end
    end
    -- В режиме Idle сохраняем прежнюю частоту независимого просмотра.
    local text,interval="ЛКМ по гексу — открыть или закрыть",0.15
    if mode~=1 then text,interval=transitionTime(span) end
    if math.abs(clock.interval-interval)>0.0001 then clock.interval=interval end
    if lastTime~=text then
      dlg:modify{id="fogHint",text=text}
      lastTime=text
    end
    if not run(redraw,false) then dlg:close();return end
    -- Обновляем ползунок при воспроизведении без повторного вызова перемотки.
    local slider=mode==2 and "fogCenter" or "fogFrame"
    if dlg.data[slider]~=tick+1 then
      syncingFrame=true
      dlg:modify{id=slider,value=tick+1}
      syncingFrame=false
    end
  end
  local function selectFogFrame()
    if syncingFrame or app.sprite~=sprite or app.layer~=layer then return end
    -- Останавливаем просмотр на выбранной фазе тумана.
    tick=dlg.data[mode==2 and "fogCenter" or "fogFrame"]-1
    step=tick
    if dlg.data.fogPlay then dlg:modify{id="fogPlay",selected=false} end
    refreshFog(false)
  end
  dlg=Dialog{title="FOG · Просмотр",onclose=function()
    if clock then clock:stop() end
    fogDialog=nil
  end}
  dlg:canvas{width=240,height=170,hexpand=false,vexpand=false,
    onpaint=function(ev)
      local gc=ev.context
      gc.color=Color{r=0,g=0,b=0}
      gc:fillRect(Rectangle(0,0,240,170))
      if preview then
        gc:drawImage(preview,0,0)
        -- Накладываем сетку после тумана, чтобы видеть стыки на закрытых гексах.
        if dlg.data.fogGrid then gc:drawImage(fogGrid(),0,0) end
      end
      gc.color=Color{r=95,g=108,b=125}
      if not preview then gc:fillText("Выбери исходный слой FOG",8,78);return end
      if mode~=1 then return end
      for _,cell in ipairs(cells) do
        if not cell.visible then gc:fillRect(Rectangle(cell.x+23,cell.y+20,2,2)) end
      end
    end,
    onmouseup=function(ev)
      if mode~=1 or ev.button~=MouseButton.LEFT or not preview then return end
      for _,cell in ipairs(cells) do
        local x,y=ev.x-cell.x,ev.y-cell.y
        local margin=inset[y+1] or inset[43-y] or 0
        if y>=0 and y<42 and x>=margin and x<48-margin then
          cell.visible=not cell.visible
          refreshFog(false)
          return
        end
      end
    end}
  dlg:newrow()
  -- Переключение режима не затрагивает активный кадр документа.
  if #modes>1 then
    dlg:combobox{id="fogMode",label="Режим",options=modes,option=modes[1],onchange=function()
      for index,name in ipairs(modes) do
        if name==dlg.data.fogMode then mode=index;break end
      end
      step,tick=0,0
      -- Показываем обе волны на общей шкале из шестнадцати кадров.
      syncingFrame=true
      dlg:modify{id="fogFrame",visible=mode~=2}
      dlg:modify{id="fogCenter",visible=mode==2}
      syncingFrame=false
      refreshFog(false)
    end}
    dlg:newrow()
  end
  dlg:slider{id="fogFrame",label="Кадр",min=1,max=8,value=tick+1,onchange=selectFogFrame}
  if #modes>1 then
    dlg:newrow()
    dlg:slider{id="fogCenter",label="Кадр",min=1,max=16,value=1,visible=false,onchange=selectFogFrame}
  end
  dlg:newrow()
  -- Выбираем закон чередования фаз для всех режимов просмотра.
  local shufflePressed=false
  dlg:combobox{id="fogIdle",label="Idle",options=shifts,option=shifts[1],onchange=function()
    local random=dlg.data.fogIdle==shifts[3]
    if random and not cells[1].startPhase then shuffleIdle() end
    -- Разрешаем обновление фаз только при случайном старте.
    shufflePressed=false
    dlg:modify{id="fogShuffle",enabled=random}
    refreshFog(false)
  end}
  -- Штатная стрелка обновления из текущей темы справа от списка Idle.
  dlg:samerow()
  dlg:canvas{id="fogShuffle",width=22,height=20,hexpand=false,vexpand=false,enabled=false,
    onpaint=function(ev)
      local gc=ev.context
      local active=dlg.data.fogIdle==shifts[3]
      local pressed=active and shufflePressed
      gc:drawThemeRect(pressed and "button_selected" or "button_normal",0,0,gc.width,gc.height)
      -- Центрируем значок 10×10 с учётом нижней кромки кнопки.
      local x,y=math.floor((gc.width-10)/2),math.floor((gc.height-10)/2)-1
      local opacity=gc.opacity
      if not active then gc.opacity=85 end
      gc:drawThemeImage(pressed and "arrow_circle_cw_selected" or "arrow_circle_cw",x,pressed and y+1 or y)
      gc.opacity=opacity
    end,
    onmousedown=function(ev)
      if ev.button~=MouseButton.LEFT or dlg.data.fogIdle~=shifts[3] then return end
      shufflePressed=true
      dlg:repaint()
    end,
    onmouseup=function(ev)
      if not shufflePressed or ev.button~=MouseButton.LEFT then return end
      shufflePressed=false
      dlg:repaint()
      -- Отменяем нажатие при отпускании мыши за пределами кнопки.
      if ev.x<0 or ev.x>=22 or ev.y<0 or ev.y>=20 or dlg.data.fogIdle~=shifts[3] then return end
      -- Перераспределяем фазы без сброса таймера, ползунка и открытых гексов.
      shuffleIdle()
      refreshFog(false)
    end}
  dlg:newrow()
  dlg:check{id="fogPlay",text="Анимация",selected=false}
  dlg:check{id="fogGrid",text="Сетка",selected=false,onclick=function() dlg:repaint() end}
  dlg:button{text="Информация",onclick=function()
    -- Пересчитываем объём по запросу, включая несохранённые правки.
    local ok,report=pcall(fogInfo,sprite,layer,source)
    if ok then showFogInfo(report)
    else app.alert{title="FOG · Расчёт размера",text=tostring(report)} end
  end}
  dlg:newrow()
  dlg:label{id="fogHint",text="Раскрытие кольца · осталось 1600 / 1600 мс"}
  clock=Timer{interval=0.15,ontick=function() refreshFog(true) end}
  fogDialog=dlg
  dlg:show{wait=false}
  clock:start()
  refreshFog(false)
end


-- Текст рисуется в фиксированной области и не меняет ширину панели.
local function paintStatus(ev)
  local gc = ev.context
  gc.color = Color{ r=35, g=35, b=35 }
  gc:fillRect(Rectangle(0, 0, gc.width, gc.height))
  gc.color = Color{r=220,g=220,b=220}
  gc:fillText(controller.message, 4, 3)
  gc.color = Color{ r=180,g=180,b=180 }
  gc:fillText(controller.sourceName and ("Слой: " .. controller.sourceName) or "Слой не привязан", 4, 17)
end

-- Переносим UTF-8 по словам и измеряем реальным шрифтом панели, длинные слова делим.
local function errorLines(gc,width)
  local lines={}
  for paragraph in ((errorText or "").."\n"):gmatch("(.-)\n") do
    local line=""
    for word in paragraph:gmatch("%S+") do
      local nextLine=line=="" and word or line.." "..word
      if gc:measureText(nextLine).width<=width then line=nextLine
      else
        if line~="" then lines[#lines+1]=line;line="" end
        for _,code in utf8.codes(word) do
          local char=utf8.char(code)
          if line~="" and gc:measureText(line..char).width>width then
            lines[#lines+1]=line;line=""
          end
          line=line..char
        end
      end
    end
    lines[#lines+1]=line
  end
  return lines
end

-- Полная ошибка доступна здесь, длинный текст прокручивается колёсиком.
local function paintError(ev)
  local gc=ev.context
  gc.color=Color{r=35,g=35,b=35}
  gc:fillRect(Rectangle(0,0,gc.width,gc.height))
  gc.color=errorText and Color{r=255,g=150,b=100} or Color{r=150,g=150,b=150}
  gc:fillText(errorText and "Ошибка" or "Ошибок нет",4,3)
  local lines=errorLines(gc,math.max(16,gc.width-8))
  local lineHeight=math.max(14,gc:measureText("Ag").height+2)
  local count=math.max(1,math.floor((gc.height-32)/lineHeight))
  errorScroll=math.max(0,math.min(errorScroll,#lines-count))
  if errorText then
    for i=1,count do
      local text=lines[errorScroll+i]
      if text then gc:fillText(text,4,17+(i-1)*lineHeight) end
    end
  end
  gc.color=Color{r=180,g=180,b=180}
  if copyNote then gc:fillText(copyNote,4,gc.height-12)
  elseif #lines>count then
    gc:fillText(string.format("%d–%d / %d, прокрутка колёсиком",errorScroll+1,
      math.min(#lines,errorScroll+count),#lines),4,gc.height-12)
  end
  -- Два листка обозначают копирование, фон и контур образуют маленькую кнопку.
  local x=gc.width-22
  errorCopyX=x
  gc.color=Color{r=90,g=90,b=90}
  gc:fillRect(Rectangle(x,1,20,15))
  gc.color=Color{r=50,g=50,b=50}
  gc:fillRect(Rectangle(x+1,2,18,13))
  gc.color=errorText and Color{r=230,g=230,b=230} or Color{r=100,g=100,b=100}
  gc:fillRect(Rectangle(x+5,4,7,8))
  gc:fillRect(Rectangle(x+8,6,7,8))
  gc.color=Color{r=50,g=50,b=50}
  gc:fillRect(Rectangle(x+9,7,5,6))
end

local function copyError()
  if not errorText then return end
  local ok=pcall(function()app.clipboard.text="Hex Repeat\n"..errorText end)
  copyNote=ok and "Ошибка скопирована" or "Не удалось скопировать ошибку"
  dialog:repaint()
end

local diagramCenters={{88,28},{152,28},{56,70},{184,70},{88,112},{152,112},{120,70}}

-- Это схема управления, её форма не заменяет пользовательскую маску на холсте.
local function diagramContains(x,y,center)
  local dx,dy=math.abs(x-center[1]),math.abs(y-center[2])
  return dy<=26 and dx<=math.min(30,30*(26-dy)/13)
end

local function paintDiagram(ev)
  local gc=ev.context
  gc.color=Color{r=35,g=35,b=35}
  gc:fillRect(Rectangle(0,0,gc.width,gc.height))
  for i,c in ipairs(diagramCenters) do
    local draw=i<=6 and controller.neighborModes[i]
    local fill=i==7 and Color{r=80,g=80,b=80}
      or (draw and Color{r=60,g=110,b=75} or Color{r=55,g=80,b=115})
    for y=-26,26 do
      local half=math.floor(math.min(30,30*(26-math.abs(y))/13))
      gc.color=Color{r=155,g=155,b=155}
      gc:fillRect(Rectangle(c[1]-half,c[2]+y,half*2+1,1))
      if half>2 and math.abs(y)<24 then
        gc.color=fill
        gc:fillRect(Rectangle(c[1]-half+2,c[2]+y,half*2-3,1))
      end
    end
    gc.color=controller.enabled and Color{r=240,g=240,b=240} or Color{r=150,g=150,b=150}
    local label=i==7 and "Центр" or (draw and "Рисовать" or "Повтор")
    -- Центрируем подпись по реальному размеру текста в текущем шрифте.
    local size=gc:measureText(label)
    gc:fillText(label,math.floor(c[1]-size.width/2),math.floor(c[2]-size.height/2))
  end
end

dialog = Dialog{ title="Hex Repeat", resizeable=true, onclose=cleanup }
_G.hexRepeatPanel = dialog
dialog:separator{ id="infoHeading", label="Информация гексагона", text="Опции" }
dialog:newrow()
dialog:check{ id="mode", label="Шаг X: —", text="Режим Hex Repeat", selected=false,
  onclick=function() requested = dialog.data.mode; modeNeedsSync=true end }
dialog:newrow()
dialog:check{ id="repeatOn", label="Сдвиг ряда X: —", text="Показывать повторы", selected=true,
  onclick=function() pendingRepeat=dialog.data.repeatOn end }
dialog:newrow()
dialog:check{ id="gridOn", label="Шаг ряда Y: —", text="Показывать сетку", selected=true,
  onclick=function()pendingGrid=dialog.data.gridOn end }
dialog:newrow()
dialog:label{ id="overlapTitle", label="Размер: —", text="Наложение по вертикали, px", hexpand=false }
dialog:samerow()
dialog:slider{ id="overlap", min=0, max=7, value=0,
  onchange=function()pendingOverlap=dialog.data.overlap end }
dialog:newrow()
dialog:check{ id="gridSolid", text="Сплошной контур", selected=false,
  onclick=function()pendingGridSolid=dialog.data.gridSolid end }
dialog:newrow()
dialog:label{ id="gridOpacityTitle", text="Непрозрачность, %", hexpand=false }
dialog:samerow()
dialog:slider{ id="gridOpacity", min=0, max=100, value=50,
  onchange=function()pendingGridOpacity=dialog.data.gridOpacity end }
dialog:newrow()
dialog:canvas{ id="neighbors", width=240, height=142, hexpand=false, vexpand=false,
  onpaint=paintDiagram, onmouseup=function(ev)
    if not controller.enabled or ev.button~=MouseButton.LEFT then return end
    for i=1,6 do
      if diagramContains(ev.x,ev.y,diagramCenters[i]) then pendingNeighbor=i;return end
    end
  end }
dialog:newrow()
dialog:check{ id="poll", text="Опрос при рисовании", selected=false }
dialog:newrow()
dialog:canvas{ id="status", width=240, height=32, vexpand=false, onpaint=paintStatus }
dialog:newrow()
dialog:canvas{ id="error", width=240, height=90, vexpand=false,
  onpaint=paintError, onwheel=function(ev)
    if errorText then errorScroll=errorScroll+(ev.deltaY>0 and 1 or (ev.deltaY<0 and -1 or 0));dialog:repaint() end
  end,
  onmouseup=function(ev)
    if ev.button==MouseButton.LEFT and ev.x>=errorCopyX and ev.x<errorCopyX+20
      and ev.y>=1 and ev.y<16 then copyError() end
  end }
dialog:newrow()
dialog:button{ text="Вернуть маску", onclick=function() restoreRequested=true end }
dialog:button{ text="Обновить", onclick=function() refreshRequested=true end }
dialog:button{ text="FOG", onclick=function() run(openFog) end }
dialog:newrow()
dialog:button{ text="Закрыть", label="Версия "..Hex.version, onclick=function() dialog:close() end }

-- Таймер обновляет только представление и контроллер, после событий документа.
timer = Timer{ interval=0.1, ontick=function()
  if closing or busy then return end
  busy = true
  ticks = ticks + 1
  local ok, problem = pcall(function()
    if requested ~= nil then
      local activate = requested
      requested = nil
      if activate then
        run(function()
          controller.setRepeats(dialog.data.repeatOn)
          controller.setGrid(dialog.data.gridOn)
          controller.setGridOpacity(dialog.data.gridOpacity)
          controller.setGridSolid(dialog.data.gridSolid)
          controller.enable()
          controller.flush(true)
        end)
      else run(controller.disable) end
    end
    if pendingRepeat~=nil then
      controller.setRepeats(pendingRepeat)
      pendingRepeat=nil
    end
    if pendingOverlap~=nil then
      local value=pendingOverlap
      pendingOverlap=nil
      if not run(function()controller.setOverlap(value)end) then
        dialog:modify{id="overlap",value=controller.overlap}
      end
    end
    if pendingGrid~=nil then
      local show=pendingGrid
      pendingGrid=nil
      run(function()controller.setGrid(show)end)
    end
    if pendingGridOpacity~=nil then
      local value=pendingGridOpacity
      pendingGridOpacity=nil
      run(function()controller.setGridOpacity(value)end)
    end
    if pendingGridSolid~=nil then
      local value=pendingGridSolid
      pendingGridSolid=nil
      run(function()controller.setGridSolid(value)end)
    end
    if pendingNeighbor then
      local index=pendingNeighbor
      pendingNeighbor=nil
      run(function()controller.toggleNeighbor(index)end)
    end
    if restoreRequested then restoreRequested=false; run(controller.restoreMask) end
    if refreshRequested then refreshRequested=false; run(controller.refreshSource) end
    if controller.enabled then
      if not run(function() controller.flush(dialog.data.poll or ticks % 10 == 0) end,false) then
        controller.disable()
      end
    end
    if not controller.enabled then
      run(function()
        if controller.resume() then
          controller.flush(true)
          if controller.enabled then
            dialog:modify{id="repeatOn",selected=controller.repeatOn}
            dialog:modify{id="gridOn",selected=controller.gridOn}
          end
        end
      end,false)
    end
    -- Не стираем нативное нажатие между MouseDown и onclick очередным тиком таймера.
    if modeNeedsSync or displayedMode~=controller.enabled then
      dialog:modify{ id="mode", selected=controller.enabled }
      displayedMode,modeNeedsSync=controller.enabled,false
    end
    if controller.error then errorText=controller.error;controller.error=nil end
    -- Настройки появляются под галочкой сетки, Undo/Redo возвращает их значения.
    local showGridControls=dialog.data.gridOn
    if gridControlsVisible~=showGridControls then
      gridControlsVisible=showGridControls
      dialog:modify{id="gridSolid",visible=showGridControls}
      dialog:modify{id="gridOpacityTitle",visible=showGridControls}
      dialog:modify{id="gridOpacity",visible=showGridControls}
    end
    local transparency=controller.getGridOpacity()
    if displayedOpacity~=transparency then
      displayedOpacity=transparency
      dialog:modify{id="gridOpacity",value=transparency}
    end
    local solid=controller.getGridSolid()
    if displayedSolid~=solid then
      displayedSolid=solid
      dialog:modify{id="gridSolid",selected=solid}
    end
    -- Значения только поясняют текущую сетку, обработчиков ввода у них нет.
    if displayedOverlap~=controller.overlap then
      displayedOverlap=controller.overlap
      dialog:modify{id="overlap",value=controller.overlap}
    end
    local geometry=controller.geometry
    local key=controller.cellWidth and table.concat({geometry.stepX,geometry.rowX,geometry.rowY,
      controller.cellWidth,controller.cellHeight},",") or "unbound"
    if displayedGeometry~=key and key~="unbound" then
      displayedGeometry=key
      dialog:modify{id="mode",label=string.format("Шаг X: %d",geometry.stepX)}
      dialog:modify{id="repeatOn",label=string.format("Сдвиг ряда X: %d",geometry.rowX)}
      dialog:modify{id="gridOn",label=string.format("Шаг ряда Y: %d",geometry.rowY)}
      dialog:modify{id="overlapTitle",label=string.format("Размер: %d×%d",controller.cellWidth,controller.cellHeight)}
    end
    if displayedError~=errorText then
      displayedError=errorText
      errorScroll,copyNote=0,nil
    end
    dialog:repaint()
  end)
  busy = false
  if not ok then
    errorText = tostring(problem)
    -- Не пытаемся перерисовывать повреждённое окно из его обработчика ошибки.
    timer:stop()
    controller.close()
    print("Hex Repeat: " .. errorText)
  end
end }
dialog:show{ wait=false, autoscrollbars=true }
timer:start()
return Hex
