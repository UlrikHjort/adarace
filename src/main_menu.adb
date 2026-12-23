--  AdaRace: a driving simulator in Ada
--  Copyright (c) 2026 Ulrik Hørlyk Hjort
--  SPDX-License-Identifier: MIT
--
with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Text_IO;

with Glib;
with Gtk.Combo_Box;
with Gtk.Enums;
with Gtk.Grid;
with Gtk.Widget;

with Controls;
with Sections;

package body Main_Menu is

   use Glib;

   --  The car's setup, in percent: one set of values for each car, kept
   --  while the other is shown in the sliders
   subtype Knob is Positive range 1 .. 8;
   type Knob_Values is array (Knob) of Integer;
   Knob_Default : constant Knob_Values := (100, 100, 100, 100, 0, 100, 100, 100);
   Tunes : array (Vehicle.Car_Kind) of Knob_Values := (others => Knob_Default);
   Knobs : array (Knob) of Gtk.Scale.Gtk_Scale;
   Setup_Car : Vehicle.Car_Kind := Vehicle.Road_GT;
   Setup_Live : Boolean := False;

   ---------------------------------------------------------------------------
   --  Remembered choices
   ---------------------------------------------------------------------------

   function Env (N : String) return String is
     (if Ada.Environment_Variables.Exists (N) then Ada.Environment_Variables.Value (N) else "");

   function Rc_File return String is (Env ("HOME") & "/.adaracerc");

   procedure Save_Choices is
      use Ada.Text_IO;
      F : File_Type;
      procedure Item (Name : String; V : Integer) is
      begin
         Put_Line (F, Name & " " & Integer'Image (V));
      end Item;
   begin
      Create (F, Out_File, Rc_File);
      Item ("track", Integer (Combo_Track.Get_Active));
      Item ("car", Integer (Combo_Car.Get_Active));
      Item ("mode", Integer (Combo_Mode.Get_Active));
      Item ("opponents", Integer (Combo_Opp.Get_Active));
      Item ("laps", Integer (Combo_Laps.Get_Active));
      Item ("gearbox", Integer (Combo_Gear.Get_Active));
      Item ("abs", Integer (Combo_Abs.Get_Active));
      Item ("tc", Integer (Combo_Tc.Get_Active));
      Item ("time", Integer (Combo_Time.Get_Active));
      Item ("skill", Integer (Combo_Skill.Get_Active));
      Item ("ffb", Integer (FFB_Scale.Get_Value));
      Item ("fov", Integer (Fov_Scale.Get_Value));
      Item ("camera", Renderer.Camera_Kind'Pos (Options.Camera));
      Item ("lesson", Integer (Combo_Lesson.Get_Active));
      Item ("aid", Integer (Combo_Aid.Get_Active));
      Item ("weather", Integer (Combo_Weather.Get_Active));
      Item ("season", Integer (Combo_Season.Get_Active));
      Item ("voice", (if Voice_On then 1 else 0));
      Item ("wear", Integer (Combo_Wear.Get_Active));
      Item ("damage", Integer (Combo_Damage.Get_Active));
      Controls.Write (Item'Access);
      --  (the circuit by its name too: its number may change)
      Put_Line (F, "road " & Track.Key (Track.Track_Id (Integer (Combo_Track.Get_Active) + 1)));
      for C in Vehicle.Car_Kind loop
         for K in Knob loop
            Item ("su" & Character'Val (48 + Vehicle.Car_Kind'Pos (C)) & Character'Val (48 + K),
                  Tunes (C) (K));
         end loop;
      end loop;
      Close (F);
   exception
      when others => null;
   end Save_Choices;

   procedure Load_Choices is
      use Ada.Text_IO;
      F : File_Type;
   begin
      if not Ada.Directories.Exists (Rc_File) then
         return;
      end if;
      Open (F, In_File, Rc_File);
      while not End_Of_File (F) loop
         declare
            Line : constant String := Get_Line (F);
            Gap : Natural := 0;
         begin
            for I in Line'Range loop
               if Line (I) = ' ' then
                  Gap := I;
                  exit;
               end if;
            end loop;
            if Gap > 0 and then Line (Line'First .. Gap - 1) = "road" then
               declare
                  T : constant Natural := Track.With_Key (Line (Gap + 1 .. Line'Last));
               begin
                  if T > 0 then
                     Combo_Track.Set_Active (Gint (T) - 1);
                  end if;
               end;
            elsif Gap > 0 then
               declare
                  N : constant String := Line (Line'First .. Gap - 1);
                  V : constant Integer := Integer'Value (Line (Gap + 1 .. Line'Last));
                  G : constant Gint := Gint (V);
               begin
                  if N = "track" then Combo_Track.Set_Active (G);
                  elsif N = "car" then Combo_Car.Set_Active (G);
                  elsif N = "mode" then Combo_Mode.Set_Active (G);
                  elsif N = "opponents" then Combo_Opp.Set_Active (G);
                  elsif N = "laps" then Combo_Laps.Set_Active (G);
                  elsif N = "gearbox" then Combo_Gear.Set_Active (G);
                  elsif N = "abs" then Combo_Abs.Set_Active (G);
                  elsif N = "tc" then Combo_Tc.Set_Active (G);
                  elsif N = "time" then Combo_Time.Set_Active (G);
                  elsif N = "skill" then Combo_Skill.Set_Active (G);
                  elsif N = "ffb" then FFB_Scale.Set_Value (Gdouble (V));
                  elsif N = "fov" then Fov_Scale.Set_Value (Gdouble (V));
                  elsif N = "camera" then Options.Camera := Renderer.Camera_Kind'Val (V);
                  elsif N = "lesson" then Combo_Lesson.Set_Active (G);
                  elsif N = "aid" then Combo_Aid.Set_Active (G);
                  elsif N = "weather" then Combo_Weather.Set_Active (G);
                  elsif N = "season" then Combo_Season.Set_Active (G);
                  elsif N = "voice" then Voice_On := V /= 0;
                  elsif N = "wear" then Combo_Wear.Set_Active (G);
                  elsif N = "damage" then Combo_Damage.Set_Active (G);
                  elsif N'Length = 4 and then N (N'First .. N'First + 1) = "su" then
                     Tunes (Vehicle.Car_Kind'Val (Integer'Value (N (N'First + 2 .. N'First + 2))))
                       (Integer'Value (N (N'First + 3 .. N'First + 3))) := V;
                  else
                     Controls.Read (N, V);
                  end if;
               end;
            end if;
         end;
      end loop;
      Close (F);
   exception
      when others => null;
   end Load_Choices;

   ---------------------------------------------------------------------------
   --  What is chosen
   ---------------------------------------------------------------------------

   function Chosen_Track return Track.Track_Id is
     (Track.Track_Id (Integer (Combo_Track.Get_Active) + 1));

   function Chosen_Car return Vehicle.Car_Kind is
     (Vehicle.Car_Kind'Val (Integer (Combo_Car.Get_Active)));

   procedure Store_Knobs is
   begin
      for K in Knob loop
         Tunes (Setup_Car) (K) := Integer (Knobs (K).Get_Value);
      end loop;
   end Store_Knobs;

   procedure Show_Knobs (C : Vehicle.Car_Kind) is
      use type Vehicle.Car_Kind;
   begin
      Setup_Car := C;
      for K in Knob loop
         Knobs (K).Set_Value (Gdouble (Tunes (C) (K)));
      end loop;
      --  (the road car has no wing to set)
      Knobs (7).Set_Sensitive (C in Vehicle.Race_GT3 | Vehicle.Hyper_AWD);
   end Show_Knobs;

   function Chosen_Setup return Vehicle.Setup is
      V : Knob_Values renames Tunes (Chosen_Car);
      function P (K : Knob) return Float is (Float (V (K)) / 100.0);
   begin
      return (Spring_F => P (1), Spring_R => P (2), Bar_F => P (3), Bar_R => P (4),
              Brake_Shift => P (5), Final_Drive => P (6), Wing => P (7), Diff => P (8));
   end Chosen_Setup;

   --  The sections of the circuit behind the menu, to choose one to practise
   Sections_Of : Natural := 0;

   procedure List_Sections is
   begin
      if Sections_Of = Track.Loaded or else Track.Loaded /= Chosen_Track then
         return;
      end if;
      Sections_Of := Track.Loaded;
      Combo_Section.Remove_All;
      Combo_Section.Append_Text
        (if Sections.Count = 0 then "The whole stage" else "Whole laps");
      for K in 1 .. Sections.Count loop
         Combo_Section.Append_Text ("Section " & Sections.Label (K));
      end loop;
      Combo_Section.Set_Active (0);
   end List_Sections;

   function In_School return Boolean is (Combo_Mode.Get_Active = 2);

   function In_Rally return Boolean is (Combo_Mode.Get_Active = 3);

   function In_Career return Boolean is (Combo_Mode.Get_Active = 8);

   function In_Season return Boolean is (Combo_Mode.Get_Active = 4 or else In_Career);

   function Two_Players return Boolean is (Combo_Mode.Get_Active = 5);

   function Hosting return Boolean is (Combo_Mode.Get_Active = 6);
   function Joining_Mode return Boolean is (Combo_Mode.Get_Active = 7);

   function Lesson_Chosen return School.Lesson_Id is
     (School.Lesson_Id (Integer (Combo_Lesson.Get_Active) + 1));

   ---------------------------------------------------------------------------
   --  The d-pad's way about
   ---------------------------------------------------------------------------

   Menu_Row : Natural := 0;
   Menu_Rows : constant := 17;

   function Row_Combo (R : Natural) return Gtk.Combo_Box_Text.Gtk_Combo_Box_Text is
     (case R is
         when 0 => Combo_Track,
         when 1 => Combo_Car,
         when 2 => Combo_Mode,
         when 3 => Combo_Opp,
         when 4 => Combo_Laps,
         when 5 => Combo_Skill,
         when 6 => Combo_Gear,
         when 7 => Combo_Abs,
         when 8 => Combo_Tc,
         when 9 => Combo_Wear,
         when 10 => Combo_Damage,
         when 11 => Combo_Time,
         when 12 => Combo_Weather,
         when 13 => Combo_Season,
         when 14 => Combo_Lesson,
         when 15 => Combo_Section,
         when others => Combo_Aid);

   procedure Move_Row (By : Integer) is
   begin
      Menu_Row := (Menu_Row + By) mod Menu_Rows;
      Row_Combo (Menu_Row).Grab_Focus;
   end Move_Row;

   procedure Change_Row (By : Integer) is
      C : constant Gtk.Combo_Box_Text.Gtk_Combo_Box_Text := Row_Combo (Menu_Row);
      Old : constant Gint := C.Get_Active;
   begin
      C.Set_Active (Old + Gint (By));
      if C.Get_Active < 0 then
         C.Set_Active (Old);
      end if;
   end Change_Row;

   ---------------------------------------------------------------------------
   --  Building it
   ---------------------------------------------------------------------------

   Todo : Actions;
   Records_Button : Gtk.Button.Gtk_Button;

   procedure Choice_Changed (Self : access Gtk.Combo_Box.Gtk_Combo_Box_Record'Class) is
      pragma Unreferenced (Self);
   begin
      Todo.Changed.all;
   end Choice_Changed;

   procedure Clicked (Self : access Gtk.Button.Gtk_Button_Record'Class) is
      use type Gtk.Button.Gtk_Button;
   begin
      if Gtk.Button.Gtk_Button (Self) = Start_Button then
         Todo.Drive.all;
      elsif Gtk.Button.Gtk_Button (Self) = Records_Button then
         Todo.Records.all;
      else
         Todo.Controls.all;
      end if;
   end Clicked;

   procedure Build_Menu is
      use Gtk.Combo_Box_Text;
      Grid : Gtk.Grid.Gtk_Grid;
      Row : Gint := 0;
      Title, Sub, Hint : Gtk.Label.Gtk_Label;

      procedure Add_Row (Text : String; W : access Gtk.Widget.Gtk_Widget_Record'Class) is
         L : Gtk.Label.Gtk_Label;
      begin
         Gtk.Label.Gtk_New (L, Text);
         L.Set_Halign (Gtk.Widget.Align_End);
         Grid.Attach (L, 0, Row);
         W.Set_Hexpand (True);
         Grid.Attach (W, 1, Row);
         Row := Row + 1;
      end Add_Row;

      procedure Make (C : out Gtk_Combo_Box_Text; Text : String; Items : String) is
         First : Natural := Items'First;
      begin
         Gtk_New (C);
         for I in Items'Range loop
            if Items (I) = '|' then
               C.Append_Text (Items (First .. I - 1));
               First := I + 1;
            end if;
         end loop;
         C.Append_Text (Items (First .. Items'Last));
         C.Set_Active (0);
         Add_Row (Text, C);
      end Make;
   begin
      Gtk.Box.Gtk_New_Vbox (Menu, False, 4);
      Menu.Set_Name ("menu");
      Menu.Set_Halign (Gtk.Widget.Align_Start);
      Menu.Set_Valign (Gtk.Widget.Align_Center);
      Menu.Set_Margin_Start (50);

      Gtk.Label.Gtk_New (Title, "ADARACE");
      Title.Set_Name ("title");
      Title.Set_Halign (Gtk.Widget.Align_Start);
      Menu.Pack_Start (Title, False, False);
      Gtk.Label.Gtk_New (Sub, "DRIVING SIMULATOR");
      Sub.Set_Name ("sub");
      Sub.Set_Halign (Gtk.Widget.Align_Start);
      Menu.Pack_Start (Sub, False, False);

      Gtk.Grid.Gtk_New (Grid);
      Grid.Set_Row_Spacing (2);
      Grid.Set_Column_Spacing (14);
      Grid.Set_Margin_Top (6);
      Menu.Pack_Start (Grid, False, False);

      Gtk_New (Combo_Track);
      for T in 1 .. Track.Track_Count loop
         Combo_Track.Append_Text (Track.Name (T));
      end loop;
      Combo_Track.Set_Active (0);
      Add_Row ("Circuit", Combo_Track);

      Gtk_New (Combo_Section);
      Add_Row ("Hot laps of", Combo_Section);

      Gtk_New (Combo_Car);
      for K in Vehicle.Car_Kind loop
         Combo_Car.Append_Text (Vehicle.Name (K));
      end loop;
      Combo_Car.Set_Active (0);
      Add_Row ("Car", Combo_Car);

      Make (Combo_Mode, "Mode", "Hot laps, against your ghost|Race against the AI|Driving school|Rally: every stage in turn|Championship: a race at every circuit|Two players: split screen|Online: host a race|Online: join a race|Career: from the Classic Cup to the Hypercars");
      Gtk_New (Combo_Lesson);
      for L in School.Lesson_Id loop
         Combo_Lesson.Append_Text (School.Title (L));
      end loop;
      Combo_Lesson.Set_Active (0);
      Add_Row ("Lesson", Combo_Lesson);
      Make (Combo_Aid, "Driving aids", "None|Coloured driving line|Line and coach's tips");
      Make (Combo_Opp, "Opponents", "1|2|3|4|5|6|7");
      Combo_Opp.Set_Active (4);
      Make (Combo_Laps, "Race laps", "3|5|10|20|45 min endurance");
      Make (Combo_Skill, "AI strength", "Easy|Medium|Hard|Alien");
      Combo_Skill.Set_Active (2);
      Make (Combo_Gear, "Gearbox",
            "Paddles, automatic clutch|H-shifter, automatic clutch|H-shifter with clutch pedal|Automatic");
      Make (Combo_Abs, "ABS", "On|Off");
      Make (Combo_Tc, "Traction control", "On|Off");
      Make (Combo_Wear, "Tyres and fuel (races)", "Fresh all race|Wear as in life|Wear three times as fast");
      Combo_Wear.Set_Active (1);
      Make (Combo_Damage, "Damage", "Off|Light|Full");
      Combo_Damage.Set_Active (1);
      Make (Combo_Time, "Light", "Morning|Noon|Golden hour|Overcast|Dawn|Dusk|Night");
      Combo_Time.Set_Active (1);
      Make (Combo_Weather, "Weather", "Clear|Rain|Fog|Snow");
      Make (Combo_Season, "Season", "Summer|Autumn|Winter|Spring");
      Combo_Weather.On_Changed (Choice_Changed'Access);
      Combo_Season.On_Changed (Choice_Changed'Access);

      Gtk.GEntry.Gtk_New (Host_Entry);
      Host_Entry.Set_Text ("localhost");
      Add_Row ("Host to join", Host_Entry);
      Gtk.Scale.Gtk_New_With_Range (FFB_Scale, Gtk.Enums.Orientation_Horizontal, 0.0, 100.0, 5.0);
      FFB_Scale.Set_Value (70.0);
      Add_Row ("Force feedback", FFB_Scale);
      Gtk.Scale.Gtk_New_With_Range (Fov_Scale, Gtk.Enums.Orientation_Horizontal, 30.0, 90.0, 1.0);
      Fov_Scale.Set_Value (55.0);
      Add_Row ("Field of view", Fov_Scale);

      Combo_Track.On_Changed (Choice_Changed'Access);
      Combo_Car.On_Changed (Choice_Changed'Access);

      Gtk.Button.Gtk_New (Start_Button, "DRIVE");
      Start_Button.Set_Name ("start");
      Start_Button.On_Clicked (Clicked'Access);
      Menu.Pack_Start (Start_Button, False, False, 6);

      Gtk.Label.Gtk_New (Status, "");
      Status.Set_Name ("wheel");
      Status.Set_Halign (Gtk.Widget.Align_Start);
      Menu.Pack_Start (Status, False, False);

      Gtk.Label.Gtk_New
        (Hint,
         "Wheel: d-pad and X choose, start.  Keys: Backspace rewinds, R back on track, Esc pause, F9 record," & ASCII.LF
         & "F11 fullscreen; the others under Controls.  Rally: choose Skovvej.  Pit box: yellow lines past the start.");
      Hint.Set_Name ("hint");
      Hint.Set_Halign (Gtk.Widget.Align_Start);
      Menu.Pack_Start (Hint, False, False);
   end Build_Menu;

   procedure Car_Changed (Self : access Gtk.Combo_Box.Gtk_Combo_Box_Record'Class) is
      pragma Unreferenced (Self);
   begin
      if Setup_Live then
         Store_Knobs;
         Show_Knobs (Chosen_Car);
      end if;
   end Car_Changed;

   procedure Setup_Reset (Self : access Gtk.Button.Gtk_Button_Record'Class) is
      pragma Unreferenced (Self);
   begin
      Tunes (Setup_Car) := Knob_Default;
      Show_Knobs (Setup_Car);
   end Setup_Reset;

   procedure Build_Setup is
      Title, Hint : Gtk.Label.Gtk_Label;
      Grid : Gtk.Grid.Gtk_Grid;
      Reset : Gtk.Button.Gtk_Button;

      procedure Row (K : Knob; Text : String; Lo, Hi : Float) is
         L : Gtk.Label.Gtk_Label;
      begin
         Gtk.Label.Gtk_New (L, Text);
         L.Set_Halign (Gtk.Widget.Align_End);
         Grid.Attach (L, 0, Gint (K));
         Gtk.Scale.Gtk_New_With_Range
           (Knobs (K), Gtk.Enums.Orientation_Horizontal, Gdouble (Lo), Gdouble (Hi), 1.0);
         Knobs (K).Set_Value (Gdouble (Knob_Default (K)));
         Knobs (K).Set_Hexpand (True);
         Grid.Attach (Knobs (K), 1, Gint (K));
      end Row;
   begin
      Gtk.Box.Gtk_New_Vbox (Setup_Box, False, 8);
      Setup_Box.Set_Name ("menu");
      Setup_Box.Set_Halign (Gtk.Widget.Align_End);
      Setup_Box.Set_Valign (Gtk.Widget.Align_Center);
      Setup_Box.Set_Margin_End (50);
      Gtk.Label.Gtk_New (Title, "CAR SETUP");
      Title.Set_Name ("sub");
      Title.Set_Halign (Gtk.Widget.Align_Start);
      Setup_Box.Pack_Start (Title, False, False);
      Gtk.Grid.Gtk_New (Grid);
      Grid.Set_Row_Spacing (4);
      Grid.Set_Column_Spacing (14);
      Setup_Box.Pack_Start (Grid, False, False);
      Row (1, "Front springs %", 70.0, 130.0);
      Row (2, "Rear springs %", 70.0, 130.0);
      Row (3, "Front anti-roll bar %", 50.0, 150.0);
      Row (4, "Rear anti-roll bar %", 50.0, 150.0);
      Row (5, "Brakes to the front", -8.0, 8.0);
      Row (6, "Final drive %", 85.0, 115.0);
      Row (7, "Wing %", 50.0, 150.0);
      Row (8, "Differential lock %", 50.0, 150.0);
      Gtk.Button.Gtk_New (Reset, "Factory settings");
      Reset.On_Clicked (Setup_Reset'Access);
      Setup_Box.Pack_Start (Reset, False, False);
      Gtk.Label.Gtk_New
        (Hint,
         "Understeers: softer front, or stiffer rear." & ASCII.LF
         & "Oversteers: stiffer front, or softer rear." & ASCII.LF
         & "Rear locks under braking: more brakes to the front." & ASCII.LF
         & "Final drive up: quicker pull, lower top speed." & ASCII.LF
         & "Wing up: more grip in fast corners, slower on straights." & ASCII.LF
         & "Diff up: more traction out, less turn in.");
      Hint.Set_Name ("hint");
      Hint.Set_Halign (Gtk.Widget.Align_Start);
      Setup_Box.Pack_Start (Hint, False, False);
      declare
         Row_Box : Gtk.Box.Gtk_Box;
         B : Gtk.Button.Gtk_Button;
      begin
         Gtk.Box.Gtk_New_Hbox (Row_Box, True, 10);
         Gtk.Button.Gtk_New (B, "Records");
         Records_Button := B;
         B.On_Clicked (Clicked'Access);
         Row_Box.Pack_Start (B);
         Gtk.Button.Gtk_New (B, "Controls");
         B.On_Clicked (Clicked'Access);
         Row_Box.Pack_Start (B);
         Setup_Box.Pack_Start (Row_Box, False, False, 6);
      end;
   end Build_Setup;

   procedure Build (Do_It : Actions) is
   begin
      Todo := Do_It;
      Build_Menu;
      Build_Setup;
   end Build;

   procedure Setup_Follows_Car is
   begin
      Show_Knobs (Chosen_Car);
      Combo_Car.On_Changed (Car_Changed'Access);
      Setup_Live := True;
   end Setup_Follows_Car;

end Main_Menu;
